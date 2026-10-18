# frozen_string_literal: true

# Base fixtures for the integration suites — see
# docs/integration_test_plan.md. Loaded by db:seed in the test environment
# only: the demo team (owned by the seeded super admin) with alice / bob /
# carol as developer / member / contractor, plus one OAuth application per
# user so OAuth and MCP cases have clients at hand. Cases reuse these users,
# change roles per scenario and prepare every other resource just-in-time.

if Rails.env.test?
  puts '==> Seeding integration base fixtures (demo-team + alice/bob/carol)...'

  # username => [display name, team role]
  demo_roles = {
    'alice' => ['Alice', TeamRole::DEVELOPER],
    'bob'   => ['Bob', TeamRole::MEMBER],
    'carol' => ['Carol', TeamRole::CONTRACTOR]
  }.freeze

  demo_roles.each do |username, (name, _ident)|
    next if User.exists?(username:)

    # Created unconfirmed and confirmed below with update_columns: confirming
    # through callbacks would mail an "email bound" notification.
    user = User.new(username:, name:, email: "#{username}@example.com",
                    password: 'Passw0rd!', need_change_password: false)
    user.skip_confirmation_notification!
    user.save!

    now = Time.current
    user.update_columns(confirmed_at: now)
    user.emails.update_all(state: Email.states[:active], confirmed_at: now)
  end

  # The super admin owns the demo team and acts in cases that need team-level
  # authority. Its password must be changed at first sign-in per seed 001 —
  # unacceptable for an automated test actor, so the flag is cleared here
  # (test database only).
  administrator = User.find_by!(username: 'administrator')
  administrator.update_columns(need_change_password: false)

  unless Team.exists?(path: 'demo-team')
    # Same recipe as the demo seed (db/seeds/demo/02_team.rb): create the
    # team through the base service, skipping Team::ManageJob's side effects.
    team = nil
    ActiveRecord::Base.transaction do
      team = Team.create!(name: 'Demo Team', path: 'demo-team', owner_id: administrator.id)
      Teams::BaseService.create_team_namespace!(team, administrator)
      Teams::BaseService.around_create_team(team, {}, administrator)
      Teams::BaseService.create_team_owner!(administrator, team)
      TicketStates::CreateTemplateService.new(team).create_type_states_template
    end

    demo_roles.each do |username, (_name, ident)|
      user = User.find_by(username:)
      next if team.team_members.exists?(user_id: user.id)

      team.team_members.create!(user_id: user.id, role_id: TeamRole.system(ident).id, active: true)
    end
  end

  # One OAuth application per user (agent-style, RFC 7591 shape) for the
  # OAuth / MCP integration cases. Idempotent by (user, name).
  User.where(username: ['administrator'] + demo_roles.keys).find_each do |user|
    name = "#{user.username} agent"
    next if OauthApplication.exists?(user:, name:)

    OauthApplication.create!(name:, description: '', site_url: '',
                             redirect_uri: 'http://127.0.0.1:33419/callback',
                             scopes: 'user:read', confidential: false,
                             dynamically_registered: true, user:)
  end
end
