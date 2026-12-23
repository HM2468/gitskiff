# frozen_string_literal: true

require_relative '../../test_helper'

# Repository settings pages for branch protection policies and webhooks. In
# the team alice is a developer (push rights, no settings), bob a member
# (read only); administrator owns the team and so administers the repo. Policy
# effects are checked through BranchProtectionPolicy / Repo#allow_push?, not
# with a git client (that is the git lane's job).
class RepoProtectionHooksWebIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-protect-hooks', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'protect-hooks', user: administrator)
  end

  def base = "/#{repo.path_with_namespace}/settings"

  # Fresh records: users memoize their repo access level, repos their policies
  def can_push?(user, branch) = Repo.find(repo.id).allow_push?(User.find(user.id), branch)
  def state_of(branch)        = BranchProtectionPolicy.protection_state_for(Repo.find(repo.id), branch)

  def policy_params(prefix, **overrides)
    {
      name: "itest #{prefix}", state: 'active', target_type: 'prefix', pattern: "#{prefix}/",
      push_permission: 'selected_users', pusher_members: alice.id.to_s,
      merge_permission: 'admins', required_approval_count: '2', require_pull_request: '1',
      exclude_branches: "#{prefix}/old", readonly_branches: "#{prefix}/frozen",
      require_status_checks: '1', strict_status_checks: '1',
      required_checks: [ '', 'ci/build', 'ci/lint' ],
      require_code_owner_review: '1', require_all_conversations_resolved: '1'
    }.merge(overrides)
  end

  # Fresh record: BranchProtectionPolicy#user_can_merge? drives PullRequestPolicy#merge! and
  # Repos::PullRequests::MergeService#validate_target_branch! — checked here through the model,
  # same as can_push? above, since exercising it through a real merge needs a git-layer PR.
  def can_merge?(user, branch)
    BranchProtectionPolicy.resolve_for(Repo.find(repo.id), branch)&.user_can_merge?(User.find(user.id))
  end

  # --- branch protection ---------------------------------------------------------

  def test_branch_protection_rule_lifecycle
    prefix = "itest-release-#{SecureRandom.hex(3)}"
    sign_in administrator
    get "#{base}/branch_protection"
    assert_response :success

    post "#{base}/branch_protection", params: { branch_protection_policy: policy_params(prefix) }
    assert_redirected_to "#{base}/branch_protection"
    assert_equal I18n.t('repos.settings.branch_protection.save_success'), flash[:notice]
    policy = repo.branch_protection_policies.find_by!(name: "itest #{prefix}")
    assert_equal [ 'selected_users', 'admins', 2, true ],
                 [ policy.push_permission, policy.merge_permission, policy.required_approval_count, policy.require_pull_request ]
    assert_equal [ true, true, %w[ci/build ci/lint], true, true ],
                 [ policy.require_status_checks, policy.strict_status_checks, policy.status_check_rules['required_checks'],
                   policy.require_code_owner_review, policy.require_all_conversations_resolved ],
                 'status-check and review-gate flags round-trip through the settings form'
    assert_equal [ [ 'prefix', "#{prefix}/" ] ], policy.targets.map { |t| [ t.target_type, t.pattern ] }
    assert_equal({ 'exclude' => [ "#{prefix}/old" ], 'readonly' => [ "#{prefix}/frozen" ] },
                 policy.exceptions.group_by(&:exception_type).transform_values { |rows| rows.map(&:branch_name) })
    assert_equal [ [ alice.id, 'pusher' ] ], policy.members.map { |m| [ m.user_id, m.permission_type ] }

    assert_equal 'protected', state_of("#{prefix}/1.0")
    assert_equal 'readonly',  state_of("#{prefix}/frozen")
    assert_equal 'none',      state_of("#{prefix}/old"), 'excluded branches fall through to no protection'
    assert can_push?(alice, "#{prefix}/1.0"), 'a selected pusher may push'
    refute can_push?(administrator, "#{prefix}/1.0"), 'selected_users only lets the listed users push'
    refute can_push?(alice, "#{prefix}/frozen"), 'nobody pushes to a read-only branch'
    assert can_push?(administrator, "#{prefix}/old")

    get "#{base}/branch_protection/#{policy.id}/edit"
    assert_response :success
    assert_includes response.body, "itest #{prefix}"

    patch "#{base}/branch_protection/#{policy.id}", params: {
      branch_protection_policy: policy_params(prefix, target_type: 'exact', pattern: "#{prefix}/1.0",
                                                      push_permission: 'no_one', pusher_members: '',
                                                      exclude_branches: '', readonly_branches: '')
    }
    assert_redirected_to "#{base}/branch_protection"
    policy.reload
    assert_equal [ [ 'exact', "#{prefix}/1.0" ] ], policy.targets.map { |t| [ t.target_type, t.pattern ] }
    assert_empty policy.exceptions, 'the update replaces the exceptions'
    assert_empty policy.members
    refute can_push?(alice, "#{prefix}/1.0"), 'no_one blocks every push'
    assert_equal 'none', state_of("#{prefix}/frozen"), 'the old prefix target is gone'

    patch "#{base}/branch_protection/#{policy.id}/state", params: { state: 'disabled' }
    assert_redirected_to "#{base}/branch_protection"
    assert policy.reload.state_disabled?
    assert_equal 'none', state_of("#{prefix}/1.0")
    assert can_push?(alice, "#{prefix}/1.0"), 'a disabled policy protects nothing'

    patch "#{base}/branch_protection/#{policy.id}/state", params: { state: 'active' }
    assert policy.reload.state_active?
    assert_equal 'protected', state_of("#{prefix}/1.0")

    delete "#{base}/branch_protection/#{policy.id}"
    assert_redirected_to "#{base}/branch_protection"
    assert_equal I18n.t('repos.settings.branch_protection.delete_success'), flash[:notice]
    refute BranchProtectionPolicy.exists?(policy.id)
    assert_equal 'none', state_of("#{prefix}/1.0")

    delete "#{base}/branch_protection/#{policy.id}"
    assert_response :not_found
  end

  # The toggle's sync runs in the request; when part of it fails, the
  # repository is handed to Repo::SyncBranchProtectionJob (which repeats
  # BranchProtectionPolicy.sync_repository) instead of staying stale until
  # the next policy change
  def test_a_failed_sync_hands_the_repository_to_the_sync_job
    prefix = "itest-sync-#{SecureRandom.hex(3)}"
    sign_in administrator
    post "#{base}/branch_protection", params: { branch_protection_policy: policy_params(prefix) }
    policy = repo.branch_protection_policies.find_by!(name: "itest #{prefix}")

    handed = []
    stub_singleton_method(Repo::SyncBranchProtectionJob, :perform_later) { |repo_id| handed << repo_id }
    stub_singleton_method(BranchProtectionPolicy, :sync_open_pull_requests) { |_repo| raise IOError, 'sync down' }
    patch "#{base}/branch_protection/#{policy.id}/state", params: { state: 'disabled' }

    assert_redirected_to "#{base}/branch_protection"
    assert_predicate policy.reload, :state_disabled?
    assert_equal 'none', state_of("#{prefix}/1.0"), 'the branch rows were synced before the failure'
    assert_equal [ repo.id ], handed
  ensure
    restore_singleton_method(BranchProtectionPolicy, :sync_open_pull_requests)
    restore_singleton_method(Repo::SyncBranchProtectionJob, :perform_later)
  end

  def test_the_sync_job_repeats_the_repository_sync
    synced = []
    stub_singleton_method(BranchProtectionPolicy, :sync_repository) { |repo| synced << repo.id }
    Repo::SyncBranchProtectionJob.perform_now(repo.id)
    assert_equal [ repo.id ], synced
  ensure
    restore_singleton_method(BranchProtectionPolicy, :sync_repository)
  end

  def test_branch_protection_rejects_invalid_rules
    prefix = "itest-invalid-#{SecureRandom.hex(3)}"
    sign_in administrator

    {
      'blank name'           => policy_params(prefix, name: ''),
      'wildcard exact match' => policy_params(prefix, target_type: 'exact', pattern: "#{prefix}/*"),
      'pattern exception'    => policy_params(prefix, readonly_branches: "#{prefix}/*")
    }.each do |label, params|
      assert_no_difference -> { repo.branch_protection_policies.count }, label do
        post "#{base}/branch_protection", params: { branch_protection_policy: params }
        assert_response :unprocessable_entity, label
      end
    end

    assert_no_difference -> { repo.branch_protection_policies.count } do
      post "#{base}/branch_protection",
           params: { branch_protection_policy: policy_params(prefix, pusher_members: 'no-such-user-itest') }
    end
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.settings.branch_protection.user_not_found', user: 'no-such-user-itest'), flash[:alert]
  end

  def test_branch_protection_needs_repo_admin
    prefix = "itest-denied-#{SecureRandom.hex(3)}"
    policy = BranchProtectionPolicy.create!(repo:, name: "itest #{prefix}", push_permission: 'no_one',
                                            created_by_id: administrator.id)
    policy.targets.create!(repo:, target_type: 'exact', pattern: prefix)

    [ alice, bob ].each do |user|
      sign_in user
      get "#{base}/branch_protection"
      assert_response :forbidden
      post "#{base}/branch_protection", params: { branch_protection_policy: policy_params("#{prefix}-new") }
      assert_response :forbidden
      patch "#{base}/branch_protection/#{policy.id}/state", params: { state: 'disabled' }
      assert_response :forbidden
      delete "#{base}/branch_protection/#{policy.id}"
      assert_response :forbidden
    end
    refute repo.branch_protection_policies.exists?(name: "itest #{prefix}-new")
    assert policy.reload.state_active?
  end

  def test_branch_protection_merger_members_restrict_merge_to_selected_users
    prefix = "itest-merger-#{SecureRandom.hex(3)}"
    policy = repo.branch_protection_policies.create!(
      name: "itest #{prefix}", push_permission: 'developers', merge_permission: 'selected_users',
      created_by_id: administrator.id
    )
    policy.targets.create!(repo:, target_type: 'prefix', pattern: "#{prefix}/")
    policy.members.create!(repo:, user: alice, permission_type: 'merger')

    assert can_merge?(alice, "#{prefix}/1.0"), 'a selected merger may merge'
    refute can_merge?(bob, "#{prefix}/1.0"), 'selected_users excludes every other repo member'
    refute can_merge?(administrator, "#{prefix}/1.0"), 'selected_users excludes even a repo admin'
  ensure
    policy&.destroy
  end

  # reviewer / maintainer policy members are the mandatory reviewer set for new PRs onto the
  # target branch (Repos::PullRequests::CreateService#policy_review_members): the caller's
  # requested reviewer_ids are ignored once the policy names reviewers of its own.
  def test_branch_protection_reviewer_and_maintainer_members_become_mandatory_pr_reviewers
    prefix = "itest-reviewers-#{SecureRandom.hex(3)}"
    policy = repo.branch_protection_policies.create!(
      name: "itest #{prefix}", push_permission: 'developers', created_by_id: administrator.id
    )
    policy.targets.create!(repo:, target_type: 'exact', pattern: repo.default_branch)
    policy.members.create!(repo:, user: alice, permission_type: 'reviewer')
    policy.members.create!(repo:, user: bob, permission_type: 'maintainer')

    pr = IntegrationTests::Fixtures.pull_request(repo, title: "itest #{prefix} pr", user: administrator,
                                                       reviewers: [ carol ]) # requested reviewer is overridden below
    assert_equal [ alice.id, bob.id ].sort, pr.pr_reviewers.pluck(:user_id).sort,
                 'the reviewer/maintainer policy members become the reviewer set regardless of the requested reviewer_ids'
    refute_includes pr.pr_reviewers.pluck(:user_id), carol.id
  ensure
    policy&.destroy
  end

  # An 'unprotected' exception stops policy resolution outright (BranchProtectionPolicy.resolve_for
  # / .protection_state_for return as soon as they hit it), while an 'exclude' exception only skips
  # that one policy and lets resolution fall through to the next matching policy — here, a
  # target_type: 'default' policy that matches every branch in the repo.
  def test_branch_protection_unprotected_exception_stops_resolution_and_default_target_falls_back
    prefix = "itest-fallback-#{SecureRandom.hex(3)}"
    branch_name = "#{prefix}/topic"

    fallback_policy = repo.branch_protection_policies.create!(
      name: "itest default #{prefix}", push_permission: 'no_one', created_by_id: administrator.id
    )
    fallback_policy.targets.create!(repo:, target_type: 'default', pattern: '*')

    prefix_policy = repo.branch_protection_policies.create!(
      name: "itest prefix #{prefix}", push_permission: 'no_one', created_by_id: administrator.id
    )
    prefix_policy.targets.create!(repo:, target_type: 'prefix', pattern: "#{prefix}/")
    exception = prefix_policy.exceptions.create!(repo:, branch_name:, exception_type: 'unprotected')

    assert_equal 'none', state_of(branch_name),
                 'an unprotected exception stops resolution even though the default-target policy would otherwise protect the branch'
    assert can_push?(administrator, branch_name)

    exception.update!(exception_type: 'exclude')
    assert_equal 'protected', state_of(branch_name),
                 'an excluded branch falls through to the next matching policy instead of stopping'
    refute can_push?(administrator, branch_name), 'the fallback default-target policy still blocks the push'

    # A branch outside the prefix target only ever matches the default target.
    assert_equal 'protected', state_of("#{prefix}-unrelated-branch")
  ensure
    prefix_policy&.destroy
    fallback_policy&.destroy
  end

  # --- webhooks --------------------------------------------------------------------

  def test_webhook_lifecycle_test_event_and_deliveries
    sign_in administrator
    get "#{base}/web_hooks"
    assert_response :success

    {
      'ftp://itest.example.com/hook'     => [ 'pull_request.created' ],
      'http://127.0.0.1/hook'            => [ 'pull_request.created' ], # blocked by the URL blocker
      'http://10.0.0.1/hook'             => [ 'pull_request.created' ],
      'http://itest.example.com/hook'    => [ 'ticket.created' ] # team-level event on a repo hook
    }.each do |url, event_keys|
      assert_no_difference -> { repo.hooks.count }, url do
        post "#{base}/web_hooks", params: { web_hook: { title: 'itest invalid', url:, event_keys: } }
      end
      assert_redirected_to "#{base}/web_hooks"
      assert flash[:alert].present?, url
    end

    # Saved while the blocker lets it through (like a host that resolves
    # publicly at save time and to loopback later): delivery re-checks it
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }
    begin
      post "#{base}/web_hooks", params: {
        web_hook: { title: 'itest lifecycle', url: 'http://127.0.0.1:9/itest-hook', event_keys: [ 'pull_request.created' ],
                    auth_type: 'token', auth_header: 'X-Itest-Token', auth_secret: 'itest-secret' }
      }
    ensure
      restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    end
    hook = repo.hooks.find_by!(title: 'itest lifecycle')
    assert_redirected_to "#{base}/web_hooks/#{hook.id}"
    assert_equal [ team.id, 'custom', administrator.id ], [ hook.team_id, hook.hook_type, hook.creator_id ]

    get "#{base}/web_hooks/#{hook.id}"
    assert_response :success
    refute_includes response.body, 'itest-secret', 'the stored secret is never echoed back'

    patch "#{base}/web_hooks/#{hook.id}", as: :json, params: {
      web_hook: { title: 'itest renamed', event_keys: [ '', 'pull_request.created', 'pull_request.merged' ], auth_secret: '' }
    }
    assert_response :success
    assert_equal I18n.t('repos.settings.web_hooks.save_success'), response.parsed_body['message']
    hook.reload
    assert_equal [ 'itest renamed', %w[pull_request.created pull_request.merged], 'itest-secret' ],
                 [ hook.title, hook.event_keys, hook.auth_secret ], 'a blank secret keeps the stored one'

    [ 'not a url', 'http://192.168.1.10/itest-hook' ].each do |url|
      patch "#{base}/web_hooks/#{hook.id}", as: :json, params: { web_hook: { url: } }
      assert_response :unprocessable_entity, url
      assert response.parsed_body['error'].present?, url
      assert_equal 'http://127.0.0.1:9/itest-hook', hook.reload.url
    end

    post "#{base}/web_hooks/#{hook.id}/test", params: { event_key: 'pull_request.merged' }
    assert_redirected_to "#{base}/web_hooks/#{hook.id}/deliveries"
    assert_equal I18n.t('repos.settings.web_hooks.test_success'), flash[:notice]
    delivery = hook.deliveries.sole
    assert_equal 'pull_request.merged', delivery.notify_event.event_key
    assert delivery.payload['metadata']['test'], 'test deliveries are flagged'
    assert delivery.skipped?, 'the URL blocker skips loopback targets'
    assert_match(/blocked url/, delivery.last_error)

    patch "#{base}/web_hooks/#{hook.id}", as: :json, params: { web_hook: { active: '0' } }
    assert_response :success
    assert_equal false, response.parsed_body['active']
    refute hook.reload.active

    post "#{base}/web_hooks/#{hook.id}/test", params: { event_key: 'pull_request.created' }
    inactive = hook.deliveries.where.not(id: delivery.id).sole
    assert inactive.skipped?
    assert_equal 'hook inactive', inactive.last_error, 'an inactive hook sends nothing'

    get "#{base}/web_hooks/#{hook.id}/deliveries"
    assert_response :success

    delete "#{base}/web_hooks/#{hook.id}"
    assert_redirected_to "#{base}/web_hooks"
    assert_equal I18n.t('repos.settings.web_hooks.delete_success'), flash[:notice]
    refute WebHook.exists?(hook.id)
    refute NotifyDelivery.exists?(id: [ delivery.id, inactive.id ]), 'deliveries go with their hook'
  end

  def test_webhook_settings_need_repo_admin
    # Never delivered: only its existence matters, and an .invalid host does
    # not resolve, so the save-time URL check is stubbed
    stub_singleton_method(Dispatcher::HttpDelivery, :blocked?) { |_target_url| false }
    begin
      hook = repo.hooks.create!(title: 'itest guarded', url: 'http://itest-hook.invalid/guarded', team_id: team.id,
                                hook_type: 'custom', event_keys: [ 'pull_request.created' ], creator: administrator)
    ensure
      restore_singleton_method(Dispatcher::HttpDelivery, :blocked?)
    end

    [ alice, bob ].each do |user|
      sign_in user
      get "#{base}/web_hooks"
      assert_response :forbidden
      post "#{base}/web_hooks", params: { web_hook: { title: 'itest denied', url: 'http://itest.example.com/denied' } }
      assert_response :forbidden
      patch "#{base}/web_hooks/#{hook.id}", as: :json, params: { web_hook: { title: 'itest hijacked' } }
      assert_response :forbidden
      post "#{base}/web_hooks/#{hook.id}/test"
      assert_response :forbidden
      delete "#{base}/web_hooks/#{hook.id}"
      assert_response :forbidden
    end
    refute repo.hooks.exists?(title: 'itest denied')
    assert_equal 'itest guarded', hook.reload.title
    assert_empty hook.deliveries
  end
end
