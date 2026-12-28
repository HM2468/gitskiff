# frozen_string_literal: true

require_relative '../../test_helper'

# Web-only pull request endpoints: the merge button, dismissing a review
# (the reviewer's own, or anyone's for an admin), and resolving inline diff
# threads. The team gives alice developer rights (PR author), dave developer
# rights too (the reviewer), and bob plain member rights (Repo Viewer);
# administrator owns the team and so administers the repo.
class PullRequestWebReviewMergeIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:reviewer) { IntegrationTests::Fixtures.create_user('itest-pr-web-reviewer') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-pr-web',
      members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, reviewer => TeamRole::DEVELOPER }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'pr-web-actions', user: administrator)
  end

  def pr_path(pull) = "/#{repo.path_with_namespace}/pull/#{pull.iid}"
  def verdict(pull, user) = pull.reload.review_verdicts[user.id]

  def submit_review(pull, user, event)
    result = Repos::PullRequests::ReviewSubmitService.new(repo, user, pull).call(event:, body: 'itest review')
    assert result[:status], result[:message]
  end

  # --- merge -----------------------------------------------------------------

  def test_merge_button_merges_the_pull_request
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web merge')

    sign_in administrator
    post "#{pr_path(pull)}/merge", params: { merge_type: 'merge' }

    assert_redirected_to pr_path(pull)
    assert_equal I18n.t('repos.pull_requests.show.merge_success'), flash[:notice]
    assert pull.reload.merged?
    refute_nil pull.merge_commit_sha
  end

  def test_merge_is_refused_without_merge_permission
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web merge denied')

    sign_in bob
    post "#{pr_path(pull)}/merge", params: { merge_type: 'merge' }

    assert_redirected_to pr_path(pull)
    assert_equal I18n.t('repos.pull_requests.errors.merge_no_permission'), flash[:alert]
    assert pull.reload.opened?
  end

  def test_merge_rejects_a_disabled_merge_type
    repo.update!(squash_enabled: false)
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web squash disabled')

    sign_in administrator
    post "#{pr_path(pull)}/merge", params: { merge_type: 'squash' }

    assert_redirected_to pr_path(pull)
    assert_match 'squash', flash[:alert].to_s
    assert pull.reload.opened?
  end

  # --- reviews -----------------------------------------------------------------

  def test_reviewer_dismisses_their_own_verdict
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, reviewers: [ administrator ],
                                                         title: 'itest web review self dismiss')

    sign_in administrator
    post "#{pr_path(pull)}/review/accept"
    assert_response :success
    assert_equal 'approved', verdict(pull, administrator)

    post "#{pr_path(pull)}/review/dismiss", params: { target_id: administrator.id }
    assert_response :success
    assert_nil verdict(pull, administrator)
    dismissed = pull.pr_reviews.order(:id).last
    assert dismissed.state_dismissed?
    assert_equal [ administrator.id, administrator.id ], [ dismissed.author_id, dismissed.dismissed_by_id ]
  end

  def test_admin_dismisses_a_blocking_review_and_others_cannot
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, reviewers: [ reviewer ],
                                                         title: 'itest web review dismiss')
    submit_review(pull, reviewer, 'request_changes')
    assert_equal 'changes_requested', verdict(pull, reviewer)

    sign_in alice
    post "#{pr_path(pull)}/review/dismiss", params: { target_id: reviewer.id }
    assert_response :unprocessable_entity
    assert_equal I18n.t('repos.pull_requests.review.dismiss_permission'), response.parsed_body['message']
    assert_equal 'changes_requested', verdict(pull, reviewer)

    sign_in administrator
    post "#{pr_path(pull)}/review/dismiss", params: { target_id: reviewer.id }
    assert_response :success
    assert_nil verdict(pull, reviewer)
    assert_equal administrator.id, pull.pr_reviews.order(:id).last.dismissed_by_id

    post "#{pr_path(pull)}/review/dismiss", params: { target_id: reviewer.id }
    assert_response :unprocessable_entity, 'a dismissed review has nothing to dismiss'
  end

  # Submitting a review needs Repo Developer on top of being an assigned
  # reviewer: a member (Repo Viewer) assigned as reviewer is refused
  def test_a_viewer_assignee_cannot_review
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, reviewers: [ bob, reviewer ],
                                                         title: 'itest web review viewer')

    sign_in bob
    post "#{pr_path(pull)}/review/accept"
    assert_response :forbidden
    assert_nil verdict(pull, bob)

    sign_in reviewer
    post "#{pr_path(pull)}/review/accept"
    assert_response :success
    assert_equal 'approved', verdict(pull, reviewer)
  end

  # --- diff threads ---------------------------------------------------------------

  def test_resolve_and_unresolve_a_diff_thread
    position = diff_thread
    url = "/#{repo.path_with_namespace}/diff_positions/#{position.id}"

    sign_in bob
    patch "#{url}/resolve", as: :json
    assert_response :forbidden, 'a reader who neither wrote the thread nor the PR cannot resolve it'
    refute position.reload.resolved_state

    sign_in alice
    patch "#{url}/resolve", as: :json
    assert_response :success
    assert response.parsed_body['resolved_state']
    assert_equal alice.id, response.parsed_body.dig('resolved_user', 'id')
    position.reload
    assert position.resolved_state
    assert_equal alice.id, position.resolved_user_id

    patch "#{url}/unresolve", as: :json
    assert_response :success
    refute response.parsed_body['resolved_state']
    refute position.reload.resolved_state
    assert_nil position.resolved_user_id
  end

  def test_diff_thread_of_another_repo_is_not_found
    position = diff_thread
    other = IntegrationTests::Fixtures.create_repo(team, path: 'pr-web-other', user: administrator)

    sign_in administrator
    patch "/#{other.path_with_namespace}/diff_positions/#{position.id}/resolve", as: :json
    assert_response :not_found
    refute position.reload.resolved_state
  end

  # --- comment targets ------------------------------------------------------

  # The comment endpoint only writes on a pull request of the repository in
  # the URL: another repository's pull request, a ticket target and a reply
  # to another pull request's comment are all refused
  def test_comments_cannot_target_another_pull_request_or_a_ticket
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest comment target')
    other_repo = IntegrationTests::Fixtures.create_repo(team, path: 'pr-web-comment-other', user: administrator)
    other_pull = IntegrationTests::Fixtures.pull_request(other_repo, user: administrator, title: 'itest other pull')
    # Posted below as target_id, which the endpoint reads as a pull request id:
    # ids of the two tables overlap on a fresh database, so skip past this repo's
    ticket = nil
    loop do
      ticket = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest comment ticket')
      break unless repo.pull_requests.exists?(id: ticket.id)
    end
    base = "/#{repo.path_with_namespace}/comments"

    sign_in alice
    assert_no_difference -> { Comment.where(repo_id: repo.id).count } do
      post base, params: { comment: { body: 'x', target_id: other_pull.id, target_type: 'PullRequest' } }, as: :json
      assert_response :not_found
      post base, params: { comment: { body: 'x', target_id: ticket.id, target_type: 'Ticket' } }, as: :json
      assert_response :not_found
    end

    post base, params: { comment: { body: 'itest root', target_id: pull.id, target_type: 'Ticket' } }, as: :json
    assert_response :success
    created = Comment.where(repo_id: repo.id).order(:id).last
    assert_equal [ 'PullRequest', pull.id ], [ created.target_type, created.target_id ], 'target_type is ignored'

    foreign = Comment.create!(target: other_pull, author: administrator, body: 'itest foreign', repo_id: other_repo.id)
    assert_no_difference -> { Comment.where(repo_id: repo.id).count } do
      post base, params: { comment: { body: 'x', target_id: pull.id, reply_id: foreign.id } }, as: :json
      assert_response :not_found
    end
  end

  private

  # An inline comment thread written by alice on her own pull request
  def diff_thread
    pull = IntegrationTests::Fixtures.pull_request(repo, user: alice, title: 'itest web diff thread')
    path = "itest/#{pull.source_branch}.md"
    refs = pull.diff_refs

    sign_in alice
    post "/#{repo.path_with_namespace}/comments", params: {
      comment: {
        body: 'Thread to resolve.', target_id: pull.id, target_type: 'PullRequest',
        diff_position_attributes: {
          new_path: path, old_path: path, new_line: 1,
          base_sha: refs.base_sha, start_sha: refs.start_sha, head_sha: refs.head_sha
        }
      }
    }, as: :json
    assert_response :success
    pull.reload.diff_positions.sole
  end
end
