#!/bin/sh
# file: init.sh (compose service init-secrets)
# Creates the missing secrets in /secrets (= ${DATA_DIR}/secrets on the host)
# before the other services start, and hands the data directories the git
# user writes to it. These secrets are internal to the stack: nobody sets or
# reads them, compose passes none of them, the services read the files.
# Existing files are never touched: the values must stay stable across
# restarts (secret_key_base signs sessions, the encryption keys decrypt
# stored columns). Back them up with the rest of DATA_DIR.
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
# ACTIVE_RECORD_ENCRYPTION_* (encrypted columns, e.g. web hook URLs and secrets)
gen active_record_encryption_primary_key 32
gen active_record_encryption_deterministic_key 32
gen active_record_encryption_key_derivation_salt 32
gen ssh_gate_status_token 16      # SSH_GATE_STATUS_TOKEN (ssh-gate "status" command)

# Readable by the git user (uid 1000) the app images run as
chown 1000:1000 . ./*
chmod 700 .
chmod 400 ./*

# Data directories the git user writes (gitaly repositories, ssh-gate host
# keys, Rails log files). Docker creates a missing bind-mount directory owned
# by root; only the top directory is changed, never its contents.
for dir in /data/repositories /data/gate-keys /data/logs; do
  chown 1000:1000 "$dir"
done
