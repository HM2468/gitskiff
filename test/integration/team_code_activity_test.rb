# frozen_string_literal: true

require_relative '../test_helper'

class TeamCodeActivityIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-team-push-counts', members: { alice => TeamRole::DEVELOPER })
  end

  def test_today_counts_pushes_instead_of_ref_events_or_daily_access_logs
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'push-counts', user: alice)
    zone = ActiveSupport::TimeZone['Asia/Shanghai']
    today = Time.utc(2026, 11, 24, 16, 30)
    yesterday = today - 1.hour
    push_id = SecureRandom.random_number(10**15)
    rows = [
      [ Event::PUSHED, today, "push:#{push_id}:ref:refs/heads/main" ],
      [ Event::TAG_PUSHED, today, "push:#{push_id}:ref:refs/tags/v1" ],
      [ Event::PUSHED, today, nil ],
      [ Event::PUSHED, yesterday, nil ],
      [ Event::CREATED, today, nil ]
    ]
    Event.insert_all!(rows.map do |action, created_at, source_key|
      { repo_id: repo.id, team_id: team.id, author_id: alice.id, action:, created_at:, source_key: }
    end)

    travel_to(today) do
      activity = Teams::DashboardService.new(alice, team, zone:).code_activity
      assert_equal [ 1, 2 ], activity.fetch(:pushes).last(2)
    end
  end
end
