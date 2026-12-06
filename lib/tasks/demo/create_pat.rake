# frozen_string_literal: true

# Demo-video pipeline, credential half (the driver lives in the separate
# demo-video-gen checkout, docs/repo-init.md there): create or reuse the demo
# users' personal access tokens.
#
#   bin/rails demo:create_pat
#
# Runs for every seeded account: the super admin (db/seeds/001_admin_user.rb)
# and the six demo-team members (DemoSeed::USERS). The demo user seed
# (db/seeds/demo/01_users.rb) already creates them in development; this task
# repeats the same step for a lost raw token (the DB keeps a digest only, so
# it is replaced) and for the other environments. The raw value is written to
# tmp/pat_<user> (gitignored) for the demo-video-gen scripts to read. See
# Seeder::DemoPat for the reuse rule.
#
#   PAT_NAME          token name; a timestamp suffix is appended on collision
#                     (default demo-video-gen)
#   PAT_SCOPES        comma-separated scopes (default repo:write; vocabulary:
#                     PersonalAccessToken::RESOURCES x ACCESS_LEVELS)
#   PAT_EXPIRY_DAYS   never | 30 | 90 | 365 (default never)
#   DEMO_ALICE_PAT    optional prior token, checked for reuse before creating

namespace :demo do
  desc 'Create (or reuse) a PAT for every demo user and drop the raw tokens in tmp/pat_<user>'
  task create_pat: :environment do
    options    = Seeder::DemoPat.options
    user_names = %w[demo-admin demo-dave demo-alice demo-jenkins demo-carol demo-bob demo-eve]
    users      = User.where(username: user_names).index_by(&:username)
    missing    = user_names.reject { |name| users.key?(name) }
    abort "user(s) not found: #{missing.join(', ')} — run `bin/rails seeder:install` first" if missing.any?

    user_names.each do |user_name|
      result = Seeder::DemoPat.ensure!(users[user_name], prior: ENV['DEMO_ALICE_PAT'].presence, **options)
      file   = "tmp/pat_#{user_name}"
      if result[:created]
        puts "==> #{user_name}: PAT created: #{result[:token].name} (#{Seeder::DemoPat.mask(result[:raw])})" \
             " — raw token written to #{file}"
      else
        puts "==> #{user_name}: PAT still valid (#{Seeder::DemoPat.mask(result[:raw])}) — reuse, #{file} in sync"
      end
    end
  rescue ArgumentError => e
    abort e.message
  rescue ActiveRecord::RecordInvalid => e
    abort e.record.errors.full_messages.to_sentence
  end
end
