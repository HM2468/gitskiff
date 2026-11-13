# frozen_string_literal: true

# Demo-video pipeline, credential half (the driver lives in the separate
# demo-video-gen checkout, docs/repo-init.md there): create or reuse the demo
# user's personal access token.
#
#   bin/rails demo:create_pat
#
# Idempotent: a still-valid token (PersonalAccessToken.authenticate — a direct
# DB lookup, so this works with the HTTP stack down) found in ENV['DEMO_ALICE_PAT']
# or tmp/pat_<user> is reused; otherwise a new one is created through the AR
# model, so validations and the system.access_token_created event match the web
# UI exactly. The raw value only exists at creation: it is written to
# tmp/pat_<user> (gitignored) for the demo-video-gen scripts to read — the DB
# keeps a digest only and a lost raw token can never be recovered.
#
#   GS_USER           user receiving the token (default demo-alice, seeded by
#                     `bin/rails seeder:demo`)
#   PAT_NAME          token name; a timestamp suffix is appended on collision
#                     (default demo-video-gen)
#   PAT_SCOPES        comma-separated scopes (default repo:write; vocabulary:
#                     PersonalAccessToken::RESOURCES x ACCESS_LEVELS)
#   PAT_EXPIRY_DAYS   never | 30 | 90 | 365 (default never)
#   DEMO_ALICE_PAT    optional prior token, checked for reuse before creating

namespace :demo do
  desc 'Create (or reuse) the demo user PAT and drop the raw token in tmp/pat_<user>'
  task create_pat: :environment do
    user_name = ENV['GS_USER'].presence || 'demo-alice'
    user = User.find_by(username: user_name)
    abort "user #{user_name} not found — run `bin/rails seeder:demo` first" unless user

    pat_file = Rails.root.join('tmp', "pat_#{user.username}")
    read_pat = -> { File.file?(pat_file) ? File.read(pat_file).strip : nil }

    candidates = [ENV['DEMO_ALICE_PAT'].presence, read_pat.call].compact.uniq
    current = candidates.find do |raw|
      (pat = PersonalAccessToken.authenticate(raw)) && pat.user_id == user.id
    end

    if current
      File.write(pat_file, "#{current}\n") unless read_pat.call == current
      puts "==> Demo PAT still valid (#{current[0, 8]}...#{current[-4, 4]}) — reuse, tmp/#{pat_file.basename} in sync"
      next
    end

    expiry = ENV['PAT_EXPIRY_DAYS'].presence || 'never'
    unless PersonalAccessToken::EXPIRY_OPTIONS.key?(expiry)
      abort "PAT_EXPIRY_DAYS must be one of: #{PersonalAccessToken::EXPIRY_OPTIONS.keys.join(', ')}"
    end

    scopes = (ENV['PAT_SCOPES'].presence || 'repo:write').split(',').map(&:strip).reject(&:blank?)
    abort 'PAT_SCOPES is empty' if scopes.empty?

    name = ENV['PAT_NAME'].presence || 'demo-video-gen'
    name = "#{name}-#{Time.current.strftime('%Y%m%d%H%M%S')}" while user.personal_access_tokens.exists?(name: name)

    token = user.personal_access_tokens.build(name: name, scopes: scopes, expiry: expiry)
    if token.save
      require 'fileutils'
      FileUtils.mkdir_p(File.dirname(pat_file))
      File.write(pat_file, "#{token.raw_token}\n")
      puts "==> Demo PAT created: #{token.name} (#{token.raw_token[0, 8]}...#{token.raw_token[-4, 4]})" \
           " — raw token written to tmp/#{pat_file.basename}"
    else
      abort token.errors.full_messages.to_sentence
    end
  end
end
