# frozen_string_literal: true

require_relative '../../test_helper'

# Computed review verdicts (PrReviewable#review_verdicts): reviews are
# appended, a reviewer's verdict is their latest approved / changes_requested
# / dismissed review, commented reviews never count, and with the repo's
# outdate_pr_rereview toggle on a review counts only for the head it was
# given against. bob reviews alice's pull requests; administrator owns the
# team. Every case that flips the toggle works on a repo of its own.
class PullRequestReviewVerdictsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-verdicts', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::DEVELOPER }
    )
  end

  # A repo whose default branch needs one approval from bob
  def approval_repo(rereview: false)
    repo = IntegrationTests::Fixtures.create_repo(team, path: "pr-verdicts-#{SecureRandom.hex(3)}", user: administrator)
    repo.update!(outdate_pr_rereview: rereview)
    policy = repo.branch_protection_policies.create!(
      name: 'itest verdict policy', push_permission: 'no_one', merge_permission: 'admins',
      required_approval_count: 1, created_by: administrator
    )
    policy.targets.create!(repo:, target_type: 'exact', pattern: repo.default_branch,
                           normalized_pattern: repo.default_branch)
    repo
  end

  def open_pull(repo) = IntegrationTests::Fixtures.pull_request(repo, user: alice, reviewers: [ bob ], title: 'itest verdicts')

  def review(pull, event, user: bob, body: nil, head_sha: nil)
    Repos::PullRequests::ReviewSubmitService.new(pull.repo, user, pull.reload).call(event:, body:, head_sha:)
  end

  # A new commit on the source branch, then the refresh the push receipt
  # schedules (PullRequest::UpdateJob → RefreshService): it moves the pull
  # head first (fetch_ref!) and reloads the diffs after, so the verdicts are
  # computed against the new head. ReloadDiffsService alone would compare the
  # stale pull head and leave the approval counting.
  def push(pull)
    old_head = pull.repo.repository.find_branch(pull.source_branch).target
    new_head = IntegrationTests::Fixtures.commit(
      pull.repo, branch: pull.source_branch, user: alice, message: 'itest: new commit',
      files: [ { method: 'add', path: "itest/push-#{SecureRandom.hex(3)}.md", content: "pushed\n" } ]
    )
    PullRequest::UpdateJob.perform_now(pull.repo_id, alice.id, old_head, new_head.id, "refs/heads/#{pull.source_branch}")
    pull.reload
  end

  def merge(pull) = Repos::PullRequests::MergeService.new(pull.repo, administrator, merge_type: 'merge').call(pull.reload)

  def test_toggle_off_keeps_an_approval_across_pushes
    pull = open_pull(approval_repo)
    assert review(pull, 'approve')[:status]
    assert pull.reload.check_state_check_approved?

    push(pull)
    assert_equal 'approved', pull.review_verdicts[bob.id]
    assert pull.check_state_check_approved?
    assert merge(pull).success?
  end

  def test_toggle_on_voids_approvals_and_change_requests_of_an_older_head
    pull = open_pull(approval_repo(rereview: true))
    assert review(pull, 'approve')[:status]
    old_head = pull.reload.diff_refs.head_sha

    push(pull)
    assert_nil pull.review_verdicts[bob.id], 'the approval was for the previous head'
    assert pull.need_check?
    blocked = merge(pull)
    refute blocked.success?
    assert_equal I18n.t('repos.pull_requests.errors.merge_review_pending'), blocked.message

    assert review(pull, 'request_changes', body: 'still wrong')[:status]
    assert pull.blocking_reviewers.exists?(user_id: bob.id)
    push(pull)
    assert_empty pull.blocking_reviewers, 'a change request for an older head no longer blocks'

    assert review(pull, 'approve')[:status]
    assert_equal 'approved', pull.reload.review_verdicts[bob.id]
    assert pull.check_state_check_approved?
    approvals = pull.pr_reviews.state_approved.order(:id)
    assert_equal old_head, approvals.first.review_head_sha
    refute_includes PrReview.latest_verdict_ids(pull.id), approvals.first.id, 'the first approval is superseded'
    assert_equal 2, approvals.count, 'reviews are appended, never rewritten'
  end

  def test_a_comment_after_approving_keeps_the_approval
    pull = open_pull(approval_repo)
    assert review(pull, 'approve')[:status]
    assert review(pull, 'comment', body: 'nit: rename this')[:status]

    assert_equal 'approved', pull.reload.review_verdicts[bob.id]
    assert pull.check_state_check_approved?
  end

  def test_a_review_for_a_stale_head_asks_to_confirm
    pull = open_pull(approval_repo(rereview: true))
    seen = pull.diff_refs.head_sha
    push(pull)
    current = pull.diff_refs.head_sha

    sign_in bob
    post "/#{pull.repo.path_with_namespace}/pull/#{pull.iid}/review/submit", params: { event: 'approve', head_sha: seen }
    assert_response :conflict
    assert_equal current, response.parsed_body['head_sha']
    assert_empty pull.pr_reviews, 'nothing is recorded for a stale head'

    post "/#{pull.repo.path_with_namespace}/pull/#{pull.iid}/review/submit", params: { event: 'approve', head_sha: current }
    assert_response :success
    assert_equal current, pull.pr_reviews.last.review_head_sha
    assert_equal 'approved', pull.reload.review_verdicts[bob.id]

    post "/#{pull.repo.path_with_namespace}/pull/#{pull.iid}/review/submit",
         params: { event: 'comment', body: 'a remark', head_sha: seen }
    assert_response :success, 'a comment is not compared against the head'
  end

  def test_merge_gate_takes_the_merged_commit
    pull = open_pull(approval_repo(rereview: true))
    assert review(pull, 'approve')[:status]
    assert_equal PullRequest::PASS_STATE, pull.reload.current_check_state
    assert_equal PullRequest::NEED_STATE, pull.current_check_state(head_sha: '0' * 40),
                 'an approval of another head does not pass the gate'
  end

  def test_only_assigned_reviewers_count
    pull = open_pull(approval_repo)
    assert review(pull, 'approve')[:status]
    pull.remove_reviewers([ bob.id ])
    pull.refresh_check_state!

    assert_empty pull.review_verdicts
    assert pull.pr_reviews.state_approved.exists?(author_id: bob.id), 'the review stays in the timeline'
    assert pull.need_check?
  end

  def test_switching_the_toggle_refreshes_open_pull_requests
    repo = approval_repo
    pull = open_pull(repo)
    assert review(pull, 'approve')[:status]
    push(pull)
    assert pull.check_state_check_approved?

    sign_in administrator
    patch "/#{repo.path_with_namespace}/settings/features", params: { repo: { outdate_pr_rereview: '1' } }
    assert_response :success
    assert repo.reload.outdate_pr_rereview?
    assert OperateLog.where(target: repo, state_type: OperateLogs::ActionCode::REPO_TOGGLE_PR_REREVIEW).exists?
    assert pull.reload.need_check?, 'the approval of the previous head stops counting at once'

    patch "/#{repo.path_with_namespace}/settings/features", params: { repo: { outdate_pr_rereview: '0' } }
    assert_response :success
    assert pull.reload.check_state_check_approved?
  end

  def test_verdicts_take_one_query_whatever_the_number_of_reviewers
    pull = open_pull(approval_repo)
    assert review(pull, 'approve')[:status]
    queries = []
    counter = ->(*, payload) { queries << payload[:sql] unless payload[:name] == 'SCHEMA' }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { pull.review_verdicts }
    assert_operator queries.size, :<=, 2, queries.join("\n")
  end

  def test_cared_covers_authored_and_assigned_pull_requests
    pull = open_pull(approval_repo)
    assert_includes PullRequest.cared(alice).ids, pull.id
    assert_includes PullRequest.cared(bob).ids, pull.id
    assert_empty pull.pr_reviewers.where(user_id: alice.id), 'no creator rows'
  end
end
