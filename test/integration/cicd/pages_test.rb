# frozen_string_literal: true

require_relative '../../test_helper'

# CI/CD slice S4 (docs/design/cicd_design.md 9): the pull request checks tab and
# merge box summary (Turbo Frames reloaded by cicd_refresh broadcasts), the
# rerun buttons, the repository run pages and the integration delivery log.
# Runs are built directly; the integration's base URL is a loopback address
# outside the allowlist, so any trigger a rerun sends is refused locally.
# The job only listens to pushes of a branch nobody pushes, so the pull
# requests each case creates trigger nothing on their own.
class CicdPagesIntegrationTest < IntegrationTests::TestCase
  include IntegrationTests::CicdRuns

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-cicd-pages',
                                           members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER,
                                                      carol => TeamRole::CONTRACTOR })
  end

  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'itest-cicd-pages', user: alice) }

  shared_fixture(:job) do
    integration = Cicd::Integration.create!(provider: 'jenkins', name: "itest #{SecureRandom.hex(3)}", scope_type: 'team',
                                            scope_id: team.id, base_url: 'http://127.0.0.1:9')
    integration.integration_repos.create!(repo:, binding_key: 'ci', trigger_path: '/hook',
                                          config: { 'checks' => [ { 'key' => 'lint', 'name' => 'Lint' },
                                                                  { 'key' => 'test', 'name' => 'Tests' }, { 'key' => 'i18n' } ],
                                                    'events' => %w[push], 'branch_filters' => %w[itest-never/*] })
  end

  def pull = @pull ||= IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd pages', user: alice)

  # One trigger on the pull request's head: lint passed, test failed, i18n
  # (declared, not requested) has no result
  def main
    return @main if @main

    @main = create_trigger(checks: %w[lint test], head_sha: pull.head_sha, pull_request: pull)
    report(@main, status: 'in_progress', details_url: 'https://ci.example/job/18/',
                 checks: [ { key: 'lint', status: 'completed', conclusion: 'success',
                             details_url: 'https://ci.example/job/18/console?selected-node=7' },
                           { key: 'test', status: 'completed', conclusion: 'failure', summary: '**2** failures' } ])
    @main.reload
  end

  def path = "/#{repo.path_with_namespace}/pull/#{pull.iid}"

  def test_the_checks_tab_and_merge_box_show_the_head_per_viewer
    main
    sign_in alice
    get path
    assert_response :success
    html = response.body
    assert_includes html, 'id="pr-checks"'
    assert_includes html, 'id="pr-merge-box"'
    assert_includes html, '<turbo-cable-stream-source'
    assert_includes html, 'ci/lint'
    assert_includes html, 'ci/i18n'
    assert_includes html, 'No result yet', 'a declared check without a run is listed as missing'
    assert_includes html, 'https://ci.example/job/18/console?selected-node=7'
    assert_includes html, '<strong>2</strong> failures', 'summaries go through the Markdown pipeline'
    assert_includes html, I18n.t('cicd.summary', count: 3, passed: 1, failed: 1, running: 0, missing: 1)
    assert_includes html, 'Rerun failed'

    sign_in bob
    get path
    assert_response :success
    assert_includes response.body, 'ci/lint'
    assert_not_includes response.body, 'Rerun failed', 'read-only members cannot rerun'

    get "#{path}/checks"
    assert_response :success
    assert_match(/\A\s*<turbo-frame [^>]*id="pr-checks"/, response.body)
    get "#{path}/merge_box"
    assert_includes response.body, 'id="pr-merge-box"'
    [ :en, :'zh-CN' ].each { |locale| I18n.with_locale(locale) { assert_not_includes response.body, 'translation missing' } }

    # A contractor is no repository member: the private repo's pull request is hidden
    sign_out bob
    sign_in carol
    get path
    assert_response :not_found
  end

  def test_reruns_need_write_access_and_are_idempotent
    main
    request_id = SecureRandom.uuid
    sign_in bob
    post "#{path}/checks/rerun", params: { job_id: job.id, mode: 'single', check_key: 'test', request_id: }
    assert_response :forbidden

    sign_in alice
    2.times do
      post "#{path}/checks/rerun", params: { job_id: job.id, mode: 'single', check_key: 'test', request_id: },
                                   headers: { 'Turbo-Frame' => 'pr-checks' }
      assert_response :success
      assert_includes response.body, 'The checks were triggered again.'
    end
    reruns = Checks::Run.pipelines.where(integration_repo_id: job.id).select { |run| run.trigger_reason == 'rerun_single' }
    assert_equal 1, reruns.size
    assert_equal [ 'ci/test' ], reruns.first.child_runs.pluck(:check_key)

    post "#{path}/checks/rerun", params: { job_id: job.id, mode: 'everything', request_id: SecureRandom.uuid }
    assert_response :not_found
    post "#{path}/checks/rerun", params: { job_id: job.id, mode: 'all', request_id: 'not-a-uuid' }
    assert_response :not_found
    post "#{path}/checks/rerun", params: { job_id: job.id, mode: 'failed', request_id: SecureRandom.uuid }
    assert_response :redirect
  end

  def test_repository_run_pages_list_main_runs_and_their_checks
    main
    sign_in alice
    get "/#{repo.path_with_namespace}/cicd"
    assert_response :success
    assert_includes response.body, 'id="cicd-runs"'
    assert_includes response.body, "/cicd/runs/#{main.id}"
    child = main.child_runs.first
    assert_not_includes response.body, "/cicd/runs/#{child.id}\"", 'the list shows main runs only'

    get "/#{repo.path_with_namespace}/cicd/runs/#{child.id}"
    assert_response :success
    assert_includes response.body, 'ci/test'
    assert_includes response.body, '<strong>2</strong> failures'
    assert_includes response.body, 'View in CI'

    get "/#{repo.path_with_namespace}/cicd", params: { status: 'in_progress', ref: main.ref }
    assert_includes response.body, "/cicd/runs/#{main.id}"
    get "/#{repo.path_with_namespace}/cicd", params: { status: 'completed' }
    assert_not_includes response.body, "/cicd/runs/#{main.id}\""

    other = IntegrationTests::Fixtures.create_repo(team, path: 'itest-cicd-pages-other', user: alice)
    get "/#{other.path_with_namespace}/cicd"
    assert_response :not_found, 'a repository without enabled jobs has no result pages'
    job.integration.integration_repos.create!(repo: other, binding_key: 'ci', trigger_path: '/hook',
                                              config: { 'checks' => [ { 'key' => 'lint' } ] })
    get "/#{other.path_with_namespace}/cicd/runs/#{main.id}"
    assert_response :not_found
  end

  def test_the_integration_page_shows_deliveries_and_sends_tests
    main
    integration = job.integration
    sign_in administrator
    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/edit"
    assert_response :success
    assert_includes response.body, 'Recent deliveries'
    assert_includes response.body, 'id="cicd-deliveries"'
    assert_includes response.body, 'Send test'

    post "/#{team.path}/settings/cicd/integrations/#{integration.id}/test"
    assert_response :redirect
    assert_match(/Test failed \(blocked\)/, flash[:notice])
    ping = integration.integration_events.where(direction: 'out').order(:id).last
    assert_equal [ 'ping', 'failed' ], [ ping.event_name, ping.state ]

    post "/#{team.path}/settings/cicd/integrations/#{integration.id}/deliveries/#{ping.id}/redeliver"
    assert_equal 'The delivery was sent again.', flash[:notice]

    # Turbo gets the opened log and the message back, not a redirect
    post "/#{team.path}/settings/cicd/integrations/#{integration.id}/test",
         headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_response :success
    assert_select 'turbo-stream[action=replace][target=cicd-delivery-log] details[open]'
    assert_select 'turbo-stream[action=flash][type=alert]'

    finished = create_trigger(checks: %w[lint], head_sha: SecureRandom.hex(20))
    Cicd::RunTransitions.finish!(finished, 'cancelled', reason: 'superseded')
    event = integration.integration_events.create!(direction: 'out', state: 'processed', delivery_id: SecureRandom.uuid,
                                                   request: { 'event' => 'check_run.requested', 'run_id' => finished.id })
    post "/#{team.path}/settings/cicd/integrations/#{integration.id}/deliveries/#{event.id}/redeliver"
    assert_match(/has finished/, flash[:notice])

    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/deliveries"
    assert_response :success
    assert_match(/\A\s*<turbo-frame [^>]*id="cicd-deliveries"/, response.body)
    assert_includes response.body, 'check_run.requested'

    # The log is folded until asked for, and holds the latest deliveries only
    PageSizes::PAGE_SIZE_SM.times do |index|
      integration.integration_events.create!(direction: 'out', state: 'processed', delivery_id: SecureRandom.uuid,
                                             request: { 'event' => "latest-#{index}" })
    end
    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/edit"
    assert_select 'details.group:not([open]) > summary h2', text: 'Recent deliveries'
    assert_select 'turbo-frame#cicd-deliveries details', PageSizes::PAGE_SIZE_SM
    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/edit", params: { deliveries: 'open' }
    assert_select 'details.group[open] > summary h2', text: 'Recent deliveries'

    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/repositories"
    assert_response :success
    assert_includes response.body, repo.name

    sign_in carol
    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/deliveries"
    assert_response :forbidden
    get "/#{team.path}/settings/cicd/integrations/#{integration.id}/repositories"
    assert_response :forbidden
  end

  private

  def create_trigger(checks:, head_sha:, pull_request: nil)
    create_cicd_trigger(job:, checks:, head_sha:, pull_request:, ref: "refs/heads/#{pull.source_branch}")
  end

  def report(main, **) = report_cicd(main, **)
end
