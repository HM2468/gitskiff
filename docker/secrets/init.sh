#!/bin/sh
# file: init.sh (compose service init-secrets)
# Creates the missing secrets in /secrets (= ${DATA_DIR}/secrets on the host)
# before the other services start. Existing files are never touched: the
# values must stay stable across restarts (secret_key_base signs sessions).
# Services read a file only when the matching value in compose.override.yml
# is empty.
set -eu
umask 077
cd /secrets

# gen <file> <random bytes>: hex-encoded, so twice as many characters
gen() {
  [ -s "$1" ] && return 0
  head -c "$2" /dev/urandom | od -An -tx1 | tr -d ' \n' > "$1"
  echo "[init-secrets] generated $1"
}

gen internal_token 32             # GITSKIFF_INTERNAL_TOKEN (internal API + gitaly auth)
gen secret_key_base 64            # SECRET_KEY_BASE

# Readable by the git user (uid 1000) the app images run as
chown 1000:1000 . ./*
chmod 700 .
chmod 400 ./*
