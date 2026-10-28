# frozen_string_literal: true

# Fixed integration fixtures for ticket CRUD tests: they run against the shared
# (development) database and always use team id=1 and the demo user alice
# (db/seeds/test.rb), found by username: ids depend on the seed order. Each
# row is used as-is when present and created once when missing.
module TicketCrudFixtures
  TEST_TEAM_ID = 1
  TEST_USERNAME = 'demo-alice'

  def fixture_user
    User.find_by(username: TEST_USERNAME) || User.create!(
      name: 'Test Fixture User',
      username: TEST_USERNAME,
      email: 'test-fixture-user@gitskiff.com',
      password: 'Passw0rd!'
    )
  end

  def fixture_team
    team = Team.find_by(id: TEST_TEAM_ID)
    return team if team

    user = fixture_user
    Team.create!(id: TEST_TEAM_ID, name: 'test-fixture-team', path: 'test-fixture-team', owner_id: user.id).tap do |t|
      # System roles are shared rows (team_id NULL), not per-team copies
      t.team_members.create!(user_id: user.id, role_id: TeamRole.system(TeamRole::OWNER).id, active: true)
      Teams::SetupDefaultsService.new(t).call
    end
  end

  def ensure_owner_membership!(team, user)
    return if user.team_member(team)&.active?

    team.team_members.create!(user_id: user.id, role_id: TeamRole.system(TeamRole::OWNER).id, active: true)
  end

  # The team's own copy of the "issue" system ticket type.
  def issue_field_set(team)
    TicketType.for_team(team).find_by!(type_name: TicketType::TICKET_TYPE_ISSUE)
  end

  alias_method :task_field_set, :issue_field_set

  def deadline_field(field_set)
    field_set.ticket_fields.find_by!(field_key: 'cf_deadline')
  end

  # deadline defaults to 30 days out so it never counts as overdue (schedule
  # inheritance clamps an overdue parent's deadline to end-of-today instead of
  # copying it — a fixed past-tense date would silently break that test).
  def create_ticket!(team:, user:, title: 'test ticket', field_set: nil, deadline: 30.days.from_now.to_date)
    field_set ||= task_field_set(team)
    resp = Tickets::CreateService.new(team, user, {
      ticket: { title:, description: 'created by test', field_set_id: field_set.id },
      ticket_field_values: [ { field_id: deadline_field(field_set).id, value: deadline.to_s } ]
    }).call
    raise "fixture ticket creation failed: #{resp.message}" unless resp.success?

    resp.payload[:ticket]
  end
end
