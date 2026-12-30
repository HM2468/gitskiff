#!/bin/sh
# One-shot setup for the optional Jenkins stack, run as root before the
# controller and agent start: makes the bind-mounted directories writable by
# uid 1000 (the jenkins user of both images), generates the SSH key pair
# the controller uses to launch the build agent (existing keys are kept), and
# copies the checkout settings and trigger signing secret of bin/rails
# ci:seed from /seed for JCasC.
set -eu

mkdir -p /data/home /data/agent-keys
chown 1000:1000 /data/home

key=/data/agent-keys/agent_ed25519
if [ ! -s "$key" ]; then
  rm -f "$key" "$key.pub"
  ssh-keygen -q -t ed25519 -N '' -C jenkins-agent -f "$key"
fi
chown -R 1000:1000 /data/agent-keys
chmod 700 /data/agent-keys
chmod 600 "$key"
chmod 644 "$key.pub"

# Files JCasC reads (docker/jenkins/casc.yaml). Without a seed run they are
# empty: anonymous checkout, no repository until ci:seed has run
rm -rf /data/seed
mkdir -p /data/seed
for name in git_username git_token repo_url signing_secret pipelines; do
  if [ -f "/seed/$name" ]; then
    cp "/seed/$name" "/data/seed/$name"
  else
    : > "/data/seed/$name"
  fi
done
chown -R 1000:1000 /data/seed
chmod 700 /data/seed
chmod 600 /data/seed/*
