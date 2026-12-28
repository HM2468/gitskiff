# frozen_string_literal: true

# Base fixtures for the integration suites — see docs/testing/integration_test_plan.md
# §3. Loaded by db:seed in the test environment only: the base set is the
# demo seed's own code (db/seeds/demo/00–02 — the demo team owned by
# demo-alice, with demo-bob / demo-eve / demo-carol / demo-dave / demo-jenkins
# as manager / maintainer / developer / member / contractor), exactly what a
# fresh install gets from seeder:install, plus the test-only extras below.
# The demo content seeds (03 sprint + tickets, 04–05 knowledge base /
# avatars) are NOT loaded: cases prepare their data just-in-time (plan §1.4)
# and count what they created.

if Rails.env.test?
  puts '==> Seeding integration base fixtures (demo seeds 00-02 + test extras)...'

  # Same recipe as the seeder:demo rake task, minus the content seeds.
  dir = Rails.root.join('db/seeds/demo')
  ActiveRecord::Base.transaction do
    %w[00_context 01_users 02_team].each { |name| load dir.join("#{name}.rb") }
  end

  administrator = DemoSeed.admin
  raise 'super admin missing — db/seeds/001_admin_user.rb did not run' if administrator.nil?

  # ---- test-only extras (no counterpart in db/seeds) ----------------------

  actors = [ administrator ] + DemoSeed.users.values

  # The demo seed (and seed 001 for the admin) forces a password change at
  # the first sign-in — right for a real install, wrong for an automated
  # test actor. Passwords stay User::INITIAL_PASSWORD.
  actors.each { |user| user.update_columns(need_change_password: false) }

  # One OAuth application per user (agent-style, RFC 7591 shape) for the
  # OAuth / MCP integration cases. Idempotent by (user, name).
  actors.each do |user|
    name = "#{user.username} agent"
    next if OauthApplication.exists?(user:, name:)

    OauthApplication.create!(name:, description: '', site_url: '',
                             redirect_uri: 'http://127.0.0.1:33419/callback',
                             scopes: 'user:read', confidential: false,
                             dynamically_registered: true, user:)
  end
end
