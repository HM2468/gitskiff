# frozen_string_literal: true

require_relative '../../test_helper'

# CI/CD slice S5 (docs/design/cicd_design.md 10): required checks chosen in branch
# protection block merging until each one passed on the commit being merged.
# Runs are built directly and reported through the real state machine.
class CicdMergeGateIntegrationTest < IntegrationTests::TestCase
  include IntegrationTests::CicdRuns

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-cicd-gate', members: { alice => TeamRole::DEVELOPER })
  end

  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'itest-cicd-gate', user: administrator) }

  # Listens to pushes of a branch nobody pushes, so pull requests trigger nothing
  shared_fixture(:job) do
    integration = Cicd::Integration.create!(provider: 'jenkins', name: "itest #{SecureRandom.hex(3)}", scope_type: 'team',
                                            scope_id: team.id, base_url: 'http://127.0.0.1:9')
    integration.integration_repos.create!(repo:, binding_key: 'ci', trigger_path: '/hook',
                                          config: { 'checks' => %w[lint test i18n].map { |key| { 'key' => key } },
                                                    'events' => %w[push], 'branch_filters' => %w[itest-never/*] })
  end

  # Required on the default branch: ci/lint and ci/test (ci/i18n is not)
  shared_fixture(:policy) do
    job
    sign_in administrator
    post "/#{repo.path_with_namespace}/settings/branch_protection", params: { branch_protection_policy: {
      name: 'itest gate', state: 'active', target_type: 'exact', pattern: repo.default_branch,
      push_permission: 'admins', merge_permission: 'admins', required_approval_count: '0',
      require_status_checks: '1', required_checks: [ '', 'ci/lint', 'ci/test' ]
    } }
    repo.branch_protection_policies.find_by!(name: 'itest gate')
  end

  def new_pull(title = 'itest cicd gate')
    policy
    IntegrationTests::Fixtures.pull_request(repo, title:, user: alice)
  end

  def gate(pull, **) = PullRequests::CheckGate.new(PullRequest.find(pull.id), **).call

  def states(pull, **) = gate(pull, **).checks.to_h { |check| [ check.name, check.state ] }

  def test_required_checks_must_pass_on_the_head
    pull = new_pull
    assert_equal({ 'ci/lint' => :missing, 'ci/test' => :missing }, states(pull))

    main = create_cicd_trigger(job:, checks: %w[lint test i18n], head_sha: pull.head_sha, pull_request: pull)
    report_cicd(main, checks: [ { key: 'lint', status: 'completed', conclusion: 'warning' },
                                { key: 'test', status: 'in_progress' },
                                { key: 'i18n', status: 'completed', conclusion: 'failure' } ])
    assert_equal({ 'ci/lint' => :passed, 'ci/test' => :pending }, states(pull), 'warning passes; ci/i18n is not required')
    report_cicd(main, checks: [ { key: 'test', status: 'completed', conclusion: 'failure' } ])
    assert_equal :failed, states(pull)['ci/test']

    rerun = create_cicd_trigger(job:, checks: %w[test], head_sha: pull.head_sha, pull_request: pull)
    assert_equal :pending, states(pull)['ci/test'], 'the rerun is the latest result'
    Cicd::RunTransitions.finish!(rerun, 'timed_out', reason: 'no_response')
    assert_equal :failed, states(pull)['ci/test'], 'a run the system ended never passes'

    passing = create_cicd_trigger(job:, checks: %w[test], head_sha: pull.head_sha, pull_request: pull)
    report_cicd(passing, checks: [ { key: 'test', status: 'completed', conclusion: 'success' } ])
    assert gate(pull).passed?
    assert_not gate(pull, head_sha: 'f' * 40).passed?, 'results of another commit never count'

    policy.update!(status_check_rules: { 'version' => 2, 'required_checks' => %w[ci/lint ci/test old/build] })
    assert_equal :missing, states(pull)['old/build'], 'a check no enabled job declares blocks'
    policy.update!(require_status_checks: false)
    assert gate(pull).passed?, 'the switch turns the gate off'
  ensure
    policy.update!(require_status_checks: true, status_check_rules: { 'version' => 2, 'required_checks' => %w[ci/lint ci/test] })
  end

  def test_branch_protection_offers_declared_checks_and_flags_stale_ones
    policy
    sign_in administrator
    base = "/#{repo.path_with_namespace}/settings/branch_protection"
    get "#{base}/#{policy.id}/edit"
    assert_response :success
    %w[ci/lint ci/test ci/i18n].each { |name| assert_includes response.body, %(value="#{name}") }
    boxes = Nokogiri::HTML(response.body).css('input[type=checkbox][name="branch_protection_policy[required_checks][]"]')
    assert_equal({ 'ci/i18n' => false, 'ci/lint' => true, 'ci/test' => true }, boxes.to_h { |box| [ box['value'], box['checked'].present? ] })

    policy.update!(status_check_rules: { 'version' => 2, 'required_checks' => %w[ci/lint old/build] })
    get "#{base}/#{policy.id}/edit"
    assert_includes response.body, 'old/build'
    assert_includes response.body, 'No enabled job declares this check any more'

    patch "#{base}/#{policy.id}", params: { branch_protection_policy: {
      name: 'itest gate', state: 'active', target_type: 'exact', pattern: repo.default_branch, push_permission: 'admins',
      merge_permission: 'admins', required_approval_count: '0', require_status_checks: '1', required_checks: [ '', 'Not/Valid' ]
    } }
    assert_response :unprocessable_entity
    assert_equal %w[ci/lint old/build], policy.reload.status_check_rules['required_checks']

    # Requiring status checks without naming one would gate nothing
    patch "#{base}/#{policy.id}", params: { branch_protection_policy: {
      name: 'itest gate', state: 'active', target_type: 'exact', pattern: repo.default_branch, push_permission: 'admins',
      merge_permission: 'admins', required_approval_count: '0', require_status_checks: '1', required_checks: [ '' ]
    } }
    assert_response :unprocessable_entity
    assert_includes response.body, 'Select at least one required check'
    assert_equal %w[ci/lint old/build], policy.reload.status_check_rules['required_checks']
  ensure
    policy.update!(status_check_rules: { 'version' => 2, 'required_checks' => %w[ci/lint ci/test] })
  end

  def test_the_merge_box_and_web_merges_follow_the_gate
    pull = new_pull('itest cicd gate merge')
    sign_in administrator
    path = "/#{repo.path_with_namespace}/pull/#{pull.iid}"

    get path
    assert_includes response.body, 'Required checks have not passed'
    assert_includes response.body, 'ci/test'
    get "#{path}/merge_box"
    assert_match(/\A\s*<turbo-frame [^>]*id="pr-merge-box"/, response.body)
    assert_includes response.body, 'target="_top"', 'merge and reopen navigate the whole page'
    assert_includes response.body, 'Required checks have not passed'

    post "#{path}/merge", params: { merge_type: 'merge' }
    assert pull.reload.opened?, 'the gate blocks the merge'
    assert_includes flash.to_h.values.join(' '), 'Required checks have not passed: ci/lint, ci/test.'

    main = create_cicd_trigger(job:, checks: %w[lint test], head_sha: pull.reload.head_sha, pull_request: pull)
    report_cicd(main, status: 'completed', conclusion: 'success',
                      checks: [ { key: 'lint', status: 'completed', conclusion: 'success' },
                                { key: 'test', status: 'completed', conclusion: 'success' } ])
    get "#{path}/merge_box"
    assert_not_includes response.body, 'Required checks have not passed'

    post "#{path}/merge", params: { merge_type: 'merge' }
    assert pull.reload.merged?, flash.to_h.inspect
  end
end
