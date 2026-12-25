#!/bin/sh
# Local buckets only; never run against customer storage.
set -eu

attempt=0
until mc alias set local http://minio:9000 minioadmin "$MINIO_ROOT_PASSWORD" >/dev/null 2>&1 && mc ready local >/dev/null 2>&1; do
  attempt=$((attempt + 1))
  if [ "$attempt" -ge 60 ]; then
    echo "MinIO did not become ready within 120 seconds" >&2
    exit 1
  fi
  sleep 2
done

for bucket in attachments code lfs images avatars gitaly-backups; do
  mc mb --ignore-existing "local/gitskiff-$bucket"
done
for bucket in images avatars; do
  mc anonymous set download "local/gitskiff-$bucket"
done
