# frozen_string_literal: true

# Base fixtures for the integration suites — see
# docs/integration_test_plan.md. Loaded by db:seed in the test environment
# only: four users and one demo team (e2e-team). Cases reuse these users and
# the team, change roles per scenario and prepare every other resource
# just-in-time.

if Rails.env.test?
  puts '==> Seeding integration base fixtures (4 users + e2e-team)...'

  e2e_roles = {
    'e2e-owner'   => TeamRole::OWNER,
    'e2e-manager' => TeamRole::MANAGER,
    'e2e-dev'     => TeamRole::DEVELOPER,
    'e2e-member'  => TeamRole::MEMBER
  }.freeze

  e2e_roles.each_key do |username|
    next if User.exists?(username:)

    # Created unconfirmed and confirmed below with update_columns: confirming
    # through callbacks would mail an "email bound" notification.
    user = User.new(username:, name: username, email: "#{username}@gitskiff.com",
                    password: 'Passw0rd!', need_change_password: false)
    user.skip_confirmation_notification!
    user.save!

    now = Time.current
    user.update_columns(confirmed_at: now)
    user.emails.update_all(state: Email.states[:active], confirmed_at: now)
  end

  unless Team.exists?(path: 'e2e-team')
    owner = User.find_by(username: 'e2e-owner')
    team = nil

    # Same recipe as the demo seed (db/seeds/demo/02_team.rb): create the
    # team through the base service, skipping Team::ManageJob's side effects.
    ActiveRecord::Base.transaction do
      team = Team.create!(name: 'e2e-team', path: 'e2e-team', owner_id: owner.id)
      Teams::BaseService.create_team_namespace!(team, owner)
      Teams::BaseService.around_create_team(team, {}, owner)
      Teams::BaseService.create_team_owner!(owner, team)
      TicketStates::CreateTemplateService.new(team).create_type_states_template
    end

    e2e_roles.each do |username, ident|
      user = User.find_by(username:)
      next if team.team_members.exists?(user_id: user.id)

      team.team_members.create!(user_id: user.id, role_id: TeamRole.system(ident).id, active: true)
    end
  end
end
