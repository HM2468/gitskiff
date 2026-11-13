# frozen_string_literal: true

# Demo-video pipeline, credential half (the driver lives in the separate
# demo-video-gen checkout, docs/repo-init.md there): register the SSH public
# key with the demo user so the demo can clone/push over SSH.
#
#   bin/rails demo:create_ssh_key
#
# Idempotent: the same key already on the demo user is a no-op; a key owned by
# another user aborts (sha256 fingerprints are unique). Creation goes through
# the AR model, so the sshkey-gem fingerprints, the key column split and the
# system.ssh_key_added event match the web profile. SSH auth (git-gate) looks
# the fingerprint up live, so the key works immediately, no restart. Ends with
# a non-fatal `ssh -T` self-check against GITSKIFF_HOST.
#
#   GS_USER         user receiving the key (default demo-alice)
#   SSH_PUB_KEY     the public key line itself, or a path to a *.pub file
#                   (a path is the reliable form — copy-pasting a 500+ char
#                   line has corrupted the blob twice before)
#   SSH_KEY_TITLE   key title (default: the key comment)
#   SKIP_SSH_CHECK  set to 1 to skip the ssh -T self-check

namespace :demo do
  desc 'Register (idempotently) the SSH public key with the demo user'
  task create_ssh_key: :environment do
    user_name = ENV['GS_USER'].presence || 'demo-alice'
    user = User.find_by(username: user_name)
    abort "user #{user_name} not found — run `bin/rails seeder:demo` first" unless user

    raw = ENV['SSH_PUB_KEY'].to_s.strip
    abort 'SSH_PUB_KEY is not set (see .env.example.dev, "Demo video tooling")' if raw.empty?
    raw = File.read(File.expand_path(raw)) if File.file?(File.expand_path(raw))
    key_line = raw.split.join(' ')
    parts = key_line.split
    abort 'SSH_PUB_KEY does not look like an OpenSSH public key line' if parts.size < 2

    existing = Key.find_by(key_content: parts[1])
    if existing
      if existing.user_id == user.id
        puts "==> SSH key already on #{user_name} (key ##{existing.id}, sha256 #{existing.sha256_fingerprint.to_s[0, 12]}...)"
      else
        abort "SSH key already belongs to #{existing.user&.username || existing.user_id} " \
              '(sha256 fingerprints are unique); use another key'
      end
    else
      key = user.keys.build(key: key_line, title: ENV['SSH_KEY_TITLE'].presence || parts[2] || "#{user_name}-demo-key")
      if key.save
        puts "==> SSH key registered to #{user_name} (key ##{key.id}, sha256 #{key.sha256_fingerprint.to_s[0, 12]}...)"
      else
        abort key.errors.full_messages.to_sentence
      end
    end

    # Non-fatal self-check: the SSH endpoint should greet the demo user
    next if ENV['SKIP_SSH_CHECK'] == '1'

    host = ENV['GITSKIFF_HOST'].presence || 'gitskiff.test'
    out = `ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -T git@#{host} 2>&1`.to_s
    if out.include?(user_name)
      puts "==> ssh -T git@#{host} authenticates as #{user_name}"
    else
      puts "==> WARNING: ssh -T git@#{host} did not greet #{user_name} — check manually"
    end
  end
end
