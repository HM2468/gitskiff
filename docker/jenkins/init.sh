#!/bin/sh
# One-shot setup for the optional Jenkins stack, run as root before the
# controller and agent start: makes the bind-mounted directories writable by
# uid 1000 (the jenkins user of both images) and generates the SSH key pair
# the controller uses to launch the build agent. Existing keys are kept.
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
