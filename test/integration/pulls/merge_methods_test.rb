# frozen_string_literal: true

require_relative '../../test_helper'

# Exercise merge, squash, and rebase against integration Gitaly. The review
# gate case uses an explicit branch policy and submits its approval through
# the same API used by clients.
class PullRequestMergeMethodsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-merge', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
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
    assert pull.need_check?, "state=#{pull.check_state}, current=#{pull.current_check_state}, poll=#{pull.review_poll_passed?}, branch=#{pull.target_branch}, policy=#{pull.current_protection_policy&.attributes}, required=#{pull.required_review_num}, reviewers=#{pull.pr_reviewers.reviewers.map { |r| [r.user_id, r.result, r.approved?, r.code_owner?] }}"

    review = api_post("#{api_base(approval_repo)}/pulls/#{pull.iid}/reviews",
                      { event: 'approve', body: 'Approved for merge' }, token: token_for(bob))
    assert_status 200, review
    assert_equal 'approved', review.json['result']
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
    refute blocked.success?, "a pending code owner review must block merge: #{blocked.message}; state=#{pull.reload.check_state}, current=#{pull.current_check_state}, already=#{pull.already_check?}, poll=#{pull.review_poll_passed?}, owner_reviewers=#{pull.code_owner_pr_reviewers.map { |r| [r.user_id, r.result, r.approved?, r.code_owner_duty&.file_path] }}"
    pull.reload
    assert pull.need_check?, "state=#{pull.check_state}, current=#{pull.current_check_state}, poll=#{pull.review_poll_passed?}, require_check=#{pull.require_check?}, branch=#{pull.target_branch}, policy=#{pull.current_protection_policy&.attributes}, owner_reviewers=#{pull.code_owner_pr_reviewers.map { |r| [r.user_id, r.result, r.code_owner_duty&.file_path] }}"

    review = api_post("#{api_base(repo)}/pulls/#{pull.iid}/reviews",
                      { event: 'approve', body: 'Code owner approved' }, token: token_for(bob))
    assert_status 200, review
    assert_equal 'approved', review.json['result']

    merged = Repos::PullRequests::MergeService.new(repo, administrator, merge_type: 'merge').call(pull)
    assert merged.success?, "code owner approval did not unblock merge: #{merged.message}"
    assert pull.reload.merged?
  ensure
    restore_singleton_method(Setting, :access_codeowner?)
  end

  private

  def api_base(target_repo)
    repo_url(target_repo.path_with_namespace)
  end
end
