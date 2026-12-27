#!/usr/bin/env bash
# file: entrypoint.sh (gitaly image)
# Renders gitaly.toml and the git-hook configs (unless mounted) and runs
# gitaly in the foreground.
set -Eeu -o pipefail

# Unset secrets come from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

: "${GITALY_STORAGE_NAME:?must equal the hostname of this container (git-gate dials <storage-name>:9999)}"
: "${GITSKIFF_RAILS_URL:?Rails base URL for the internal API, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
# Explicit variable list: the APPDIR placeholders must survive for the hook
# binaries to expand at runtime
for hook in pre-receive update; do
  conf="$GITSKIFF_HOOK_DIR/config/$hook.yml"
  [ -f "$conf" ] || envsubst \
    '$GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN' \
    < "$GITSKIFF_HOOK_DIR/templates/$hook.yml.tmpl" > "$conf"
done

mkdir -p "$GITSKIFF_HOOK_DIR/logs"
envsubst < /opt/gitskiff/gitaly/gitaly.toml.tmpl > /opt/gitskiff/gitaly/gitaly.toml

# Server-side backups (BackupRepository / RestoreRepository) are enabled by
# GITALY_BACKUP_URL, e.g. s3://<bucket>?endpoint=http://minio:9000&use_path_style=true
# for MinIO (the endpoint needs its scheme) or s3://<bucket>?region=eu-west-1
# for AWS S3; parameters: https://pkg.go.dev/gocloud.dev/blob/s3blob#URLOpener.
# S3 credentials come from AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY.
# Unset: no [backup] section.
if [ -n "${GITALY_BACKUP_URL:-}" ]; then
  case "$GITALY_BACKUP_URL" in
    *'"'* | *'\'*) echo "GITALY_BACKUP_URL must not contain quotes or backslashes" >&2; exit 1 ;;
  esac
  printf '\n[backup]\ngo_cloud_url = "%s"\nlayout = "%s"\n' \
    "$GITALY_BACKUP_URL" "${GITALY_BACKUP_LAYOUT:-pointer}" >> /opt/gitskiff/gitaly/gitaly.toml
fi
# The daily repository maintenance starts at GITALY_MAINTENANCE_START_HOUR
# (0-23, midnight when unset) in GITSKIFF_CRON_TIME_ZONE, the zone the Sidekiq
# cron jobs are scheduled in (UTC when unset). Midnight ends before the backup
# window (01:00) and the nightly cleanups (03:00). Gitaly itself stays in UTC.
maintenance_hour=${GITALY_MAINTENANCE_START_HOUR:-0}
case "$maintenance_hour" in
  [0-9] | 1[0-9] | 2[0-3]) ;;
  *) echo "GITALY_MAINTENANCE_START_HOUR must be an hour from 0 to 23" >&2; exit 1 ;;
esac
maintenance_zone=${GITSKIFF_CRON_TIME_ZONE:-UTC}
case "$maintenance_zone" in
  *'"'* | *'\'*) echo "GITSKIFF_CRON_TIME_ZONE must be an IANA zone name" >&2; exit 1 ;;
esac
printf '\n[daily_maintenance]\nstart_hour = %s\nstart_minute = 0\ntime_zone = "%s"\nduration = "10m"\nstorages = ["%s"]\n' \
  "$maintenance_hour" "$maintenance_zone" "$GITALY_STORAGE_NAME" >> /opt/gitskiff/gitaly/gitaly.toml
exec /opt/gitskiff/gitaly/bin/gitaly /opt/gitskiff/gitaly/gitaly.toml
