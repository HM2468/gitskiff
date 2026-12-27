# frozen_string_literal: true

require_relative '../../test_helper'

# Exercise merge, squash, and rebase against integration Gitaly. The review
# gate cases use an explicit branch policy and submit their approval through
# the same API used by clients — by bob, a Repo Developer (reviewing needs
# Repo Developer and above).
class PullRequestMergeMethodsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-merge', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::DEVELOPER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'merge-methods', user: administrator).tap do |r|
      r.update!(squash_enabled: true, rebase_enabled: true)
    end
  end
  shared_fixture(:approval_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'approval-gate', user: administrator)
  end

  def test_merge_squash_and_rebase_strategies
    %w[merge squash rebase].each do |strategy|
      pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: "itest #{strategy} merge")
      result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: strategy).call(pull)

      assert result.success?, "#{strategy} merge failed: #{result.message}"
      assert pull.reload.merged?
      assert_equal strategy, pull.merge_method
      refute_nil pull.merge_commit_sha
    end
  end

  def test_each_strategy_records_what_it_brought_into_the_target_branch
    { 'merge' => 3, 'squash' => 1, 'rebase' => 2 }.each do |strategy, count|
      pull = two_commit_pull_request("itest #{strategy} range")
      base = target_tip
      result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: strategy).call(pull)
      assert result.success?, "#{strategy} merge failed: #{result.message}"

      info = PrInfo.find_by!(pull_request_id: pull.id)
      assert_equal base, info.merged_base_sha, strategy
      assert_equal count, info.merged_commit_shas.size, strategy
      assert_equal target_tip, info.merged_commit_shas.last, strategy
      assert_equal target_tip, pull.reload.merge_commit_sha, strategy
      assert_nil info.merge_intent, strategy
    end
  end

  def test_the_branch_does_not_move_when_the_intent_cannot_be_written
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest intent write failure')
    base = target_tip
    stub_singleton_method(PullRequests::MergeIntent, :record!) { |*, **| raise ActiveRecord::StatementInvalid, 'down' }

    %w[merge squash rebase].each do |strategy|
      result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: strategy).call(pull)
      refute result.success?, strategy
      assert_equal base, target_tip, strategy
    end
    assert pull.reload.opened?
  ensure
    restore_singleton_method(PullRequests::MergeIntent, :record!)
  end

  def test_an_error_after_the_branch_moved_still_merges
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest error after update')
    repository = repo.repository
    original = repository.method(:merge)
    stub_singleton_method(repository, :merge) do |*args, **kwargs, &block|
      original.call(*args, **kwargs, &block)
      raise GRPC::Internal, 'post-receive failed'
    end

    result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: 'merge').call(pull)
    assert result.success?, result.message
    assert pull.reload.merged?
    assert PrInfo.find_by!(pull_request_id: pull.id).merged_commit_shas.present?
  ensure
    restore_singleton_method(repository, :merge)
  end

  def test_a_target_that_moved_refuses_the_merge_and_drops_the_intent
    %w[merge squash rebase].each do |strategy|
      pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: "itest moved #{strategy}")
      original = PullRequests::MergeIntent.method(:record!)
      test_case = self
      stub_singleton_method(PullRequests::MergeIntent, :record!) do |*args, **kwargs|
        original.call(*args, **kwargs)
        test_case.send(:commit_to_target, "moved-#{strategy}")
      end

      result = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: strategy).call(pull)
      restore_singleton_method(PullRequests::MergeIntent, :record!)

      refute result.success?, strategy
      assert_includes result.message, repo.default_branch, strategy
      assert pull.reload.opened?, strategy
      assert_nil PrInfo.find_by!(pull_request_id: pull.id).merge_intent, strategy
    end
  end

  def test_an_unfinished_merge_is_completed_by_the_post_receive_refresh
    pull, base, tip = merge_without_finalizing('itest post receive')

    Repos::PullRequests::RefreshService.new(repo, administrator).call(base, tip, "refs/heads/#{repo.default_branch}")

    assert pull.reload.merged?
    assert_equal tip, pull.merge_commit_sha
    assert_equal base, PrInfo.find_by!(pull_request_id: pull.id).merged_base_sha
  end

  def test_the_settle_job_completes_or_drops_stale_intents
    landed, base, = merge_without_finalizing('itest settle landed')
    abandoned = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest settle abandoned')
    PullRequests::MergeIntent.record!(abandoned, base: target_tip, tip: abandoned.diff_refs.head_sha,
                                                 method: 'merge', user_id: administrator.id)
    PrInfo.where(pull_request_id: [ landed.id, abandoned.id ]).find_each do |info|
      info.update_columns(merge_intent: info.merge_intent.merge('started_at' => 1.hour.ago.iso8601))
    end

    PullRequest::SettleMergeIntentsJob.perform_now

    assert landed.reload.merged?
    assert_equal base, PrInfo.find_by!(pull_request_id: landed.id).merged_base_sha
    assert abandoned.reload.opened?
    assert_nil PrInfo.find_by!(pull_request_id: abandoned.id).merge_intent
  end

  def test_an_outside_fast_forward_records_only_the_pull_requests_commits
    pull = two_commit_pull_request('itest outside fast forward')
    base = target_tip
    head = pull.diff_refs.head_sha
    repo.repository.raw_repository.ff_merge(administrator, head, repo.default_branch)
    commit_to_target('stacked-on-head')

    Repos::PullRequests::RefreshService.new(repo, administrator)
                                       .call(base, target_tip, "refs/heads/#{repo.default_branch}")

    info = PrInfo.find_by!(pull_request_id: pull.id)
    assert pull.reload.merged?
    assert_equal head, pull.merge_commit_sha
    assert_equal base, info.merged_base_sha
    assert_equal 2, info.merged_commit_shas.size
  end

  def test_an_outside_merge_commit_is_recorded_over_its_first_parent
    pull = two_commit_pull_request('itest outside merge commit')
    commit_to_target('diverged')
    base = target_tip
    repo.repository.raw_repository.merge(administrator, pull.diff_refs.head_sha, repo.default_branch,
                                         'merged elsewhere') { nil }
    merge_commit = target_tip

    Repos::PullRequests::RefreshService.new(repo, administrator)
                                       .call(base, merge_commit, "refs/heads/#{repo.default_branch}")

    info = PrInfo.find_by!(pull_request_id: pull.id)
    assert pull.reload.merged?
    assert_equal merge_commit, pull.merge_commit_sha
    assert_equal base, info.merged_base_sha
    assert_equal 3, info.merged_commit_shas.size
  end

  def test_approval_requirement_blocks_merge_until_assigned_reviewer_approves
    policy = approval_repo.branch_protection_policies.create!(
      name: 'itest approval policy', push_permission: 'no_one', merge_permission: 'admins',
      required_approval_count: 1, created_by: administrator
    )
    policy.targets.create!(repo: approval_repo, target_type: 'exact', pattern: approval_repo.default_branch,
                           normalized_pattern: approval_repo.default_branch)
    policy.members.create!(repo: approval_repo, user: bob, permission_type: 'reviewer')
    pull = IntegrationTests::Fixtures.pull_request(approval_repo, user: alice, reviewers: [ bob ],
                                                   title: 'itest approval required')

    blocked = Repos::PullRequests::MergeService.new(approval_repo, administrator, merge_type: 'merge').call(pull)
    refute blocked.success?, "an unapproved PR must not merge: #{blocked.message}"
    pull.reload
    assert pull.need_check?, "state=#{pull.check_state}, current=#{pull.current_check_state}, poll=#{pull.review_poll_passed?}, branch=#{pull.target_branch}, policy=#{pull.current_protection_policy&.attributes}, required=#{pull.required_review_num}, verdicts=#{pull.review_verdicts}"

    review = api_post("#{api_base(approval_repo)}/pulls/#{pull.iid}/reviews",
                      { event: 'approve', body: 'Approved for merge' }, token: token_for(bob))
    assert_status 200, review
    assert_equal 'approved', review.json['state']
    assert pull.reload.already_check?

    merged = Repos::PullRequests::MergeService.new(approval_repo, administrator, merge_type: 'merge').call(pull)
    assert merged.success?, "approved PR failed to merge: #{merged.message}"
    assert pull.reload.merged?
  end

  def test_code_owner_approval_blocks_merge_until_owner_approves
    IntegrationTests::Fixtures.commit(
      repo, branch: repo.default_branch,
      files: [ { method: 'add', path: 'CODEOWNERS', content: "* @#{bob.username}\n" } ],
      message: 'itest: add code owners', user: administrator
    )

    policy = repo.branch_protection_policies.create!(
      name: 'itest code owner policy', push_permission: 'no_one', merge_permission: 'admins',
      required_approval_count: 0, require_code_owner_review: true, created_by: administrator
    )
    policy.targets.create!(repo:, target_type: 'exact', pattern: repo.default_branch,
                           normalized_pattern: repo.default_branch)
    policy.members.create!(repo:, user: bob, permission_type: 'reviewer')

    stub_singleton_method(Setting, :access_codeowner?) { |_repo_id| true }
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest code owner approval')
    owner_review = pull.code_owner_pr_reviewers.find_by!(user_id: bob.id)
    assert owner_review.code_owner_duty.present?

    blocked = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: 'merge').call(pull)
    refute blocked.success?, "a pending code owner review must block merge: #{blocked.message}; state=#{pull.reload.check_state}, current=#{pull.current_check_state}, already=#{pull.already_check?}, poll=#{pull.review_poll_passed?}, verdicts=#{pull.review_verdicts}"
    pull.reload
    assert pull.need_check?, "state=#{pull.check_state}, current=#{pull.current_check_state}, poll=#{pull.review_poll_passed?}, require_check=#{pull.require_check?}, branch=#{pull.target_branch}, policy=#{pull.current_protection_policy&.attributes}, verdicts=#{pull.review_verdicts}"

    review = api_post("#{api_base(repo)}/pulls/#{pull.iid}/reviews",
                      { event: 'approve', body: 'Code owner approved' }, token: token_for(bob))
    assert_status 200, review
    assert_equal 'approved', review.json['state']

    merged = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: 'merge').call(pull)
    assert merged.success?, "code owner approval did not unblock merge: #{merged.message}"
    assert pull.reload.merged?
  ensure
    restore_singleton_method(Setting, :access_codeowner?)
  end

  private

  def target_tip
    repo.repository.raw_repository.find_branch(repo.default_branch).target
  end

  def commit_to_target(name)
    IntegrationTests::Fixtures.commit(
      repo, branch: repo.default_branch,
      files: [ { method: 'add', path: "itest/#{name}-#{SecureRandom.hex(4)}.md", content: "#{name}\n" } ],
      message: "itest: #{name}", user: administrator
    )
  end

  def two_commit_pull_request(title)
    source = "itest-range-#{SecureRandom.hex(4)}"
    %w[one two].each do |name|
      IntegrationTests::Fixtures.commit(
        repo, branch: source,
        files: [ { method: 'add', path: "itest/#{source}-#{name}.md", content: "#{name}\n" } ],
        message: "itest: #{name}", user: alice
      )
    end
    params = { title:, source_branch: source, target_branch: repo.default_branch }
    Repos::PullRequests::CreateService.new(repo, alice, params).call.reload
  end

  # What a process that dies right after the branch moved leaves behind
  def merge_without_finalizing(title)
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title:)
    base = target_tip
    repo.repository.merge(administrator, pull.diff_refs.head_sha, pull, title, base:, remote_ip: nil) do |tip|
      PullRequests::MergeIntent.record!(pull, base:, tip:, method: 'merge', user_id: administrator.id)
    end
    [ pull, base, target_tip ]
  end

  def api_base(target_repo)
    repo_url(target_repo.path_with_namespace)
  end
end
