# frozen_string_literal: true

require_relative '../../test_helper'

# Repo Insights pages (traffic, contributors, activity, languages). The repo
# lives in a team of its own where alice and bob are developers: alice wrote
# the README and fixture commits, bob one more commit; access logs are
# written directly so the traffic KPIs are exact.
class RepoInsightsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:repo) do
    team = IntegrationTests::Fixtures.create_team(
      'itest-insights', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::DEVELOPER }
    )
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-insights', files: { 'a.rb' => "puts 1\n" })
    IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch, message: 'itest: bob commit', user: bob,
                                            files: [ { method: 'add', path: 'b.rb', content: "puts 2\n" } ])
    repo
  end

  def insights = "/#{repo.path_with_namespace}/insights"

  # Chart.js config the chart card hands to the chart Stimulus controller
  def chart_config
    node = css_select('[data-controller="chart"]').first
    assert node, 'the chart card renders a chart'
    JSON.parse(node['data-chart-config-value'])
  end

  def log_access(user, type)
    now = Time.current
    AccessLog.create!(repo_id: repo.id, team_id: repo.team_id, user_id: user.id, access_type: type,
                      year: now.year, month: now.month, day: now.day)
  end

  def test_traffic_counts_distinct_pullers_and_pushers_and_records_the_visit
    log_access(bob, 'http_pull')
    log_access(carol, 'ssh_pull')
    log_access(bob, 'http_push')
    log_access(alice, 'web_push')

    sign_in alice
    get insights
    assert_response :success
    _visitors, pullers, pushers = css_select('p.text-2xl').map { |p| p.text.strip.to_i }
    # Pullers: bob and carol. Pushers: alice and bob — the fixture commits
    # count as alice's web pushes once their push receipts are processed,
    # which only the git lane does, so her web push is logged here; bob's
    # extra http push does not add a user
    assert_equal [ 2, 2 ], [ pullers, pushers ]
    assert_includes chart_config.dig('data', 'datasets').map { |d| d['label'] },
                    I18n.t('repos.insights.access_types.http_pull')

    assert AccessLog.exists?(repo_id: repo.id, user_id: alice.id, access_type: 'web_view'),
           'opening the page records a daily web view'
  end

  def test_contributors_lists_commit_authors_with_counts
    sign_in alice
    get "#{insights}/contributors"
    assert_response :success
    assert_includes response.body, alice.name
    assert_includes response.body, bob.name
    assert_includes response.body, I18n.t('repos.contributors.commits_count', count: 1)

    get "#{insights}/contributors", params: { ref: 'no-such-ref-itest' }
    assert_response :success
    assert_select '[data-controller="chart"]', 0
  end

  def test_activity_charts_member_contributions
    IntegrationTests::Fixtures.pull_request(repo, title: 'itest insights pr')

    sign_in alice
    get "#{insights}/activity"
    assert_response :success
    config = chart_config
    assert_includes config.dig('data', 'labels'), alice.name
    opened = config.dig('data', 'datasets').find { |d| d['label'] == I18n.t('repos.insights.contribution_kinds.prs_opened') }
    assert_operator opened['data'][config.dig('data', 'labels').index(alice.name)], :>=, 1
  end

  def test_languages_chart_reflects_the_stats
    repo.update_columns(lang_stats: [ { language: 'Ruby', color: '#701516', percent: 75.0 },
                                      { language: 'Shell', color: '#89e051', percent: 25.0 } ])

    sign_in alice
    get "#{insights}/languages"
    assert_response :success
    assert_equal [ 'Ruby 75.0%', 'Shell 25.0%' ], chart_config.dig('data', 'labels')
  end

  def test_private_repo_insights_are_hidden_from_outsiders
    sign_in IntegrationTests::Fixtures.create_user('itest-insights')
    %w[insights insights/contributors insights/activity insights/languages].each do |page|
      get "/#{repo.path_with_namespace}/#{page}"
      assert_response :not_found, page
    end

    sign_out :user
    get insights
    assert_response :redirect, 'anonymous visitors are sent to log in'
  end
end
