# frozen_string_literal: true

require_relative '../../test_helper'

# Comments panel of a team ticket on the Web. alice (developer) writes the
# ticket and comments; bob (member) is neither the comment author nor a team
# admin; administrator owns the team; outsiders are not team members at all.
class TicketWebDiscussionsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-ticket-disc', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end

  shared_fixture(:ticket) do
    IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', title: 'itest ticket discussions')
  end

  def base = "/#{team.path}/tickets/#{ticket.id}"

  def create_comment(body, subject: ticket)
    post "/#{team.path}/tickets/#{subject.id}/comments", params: { body: }, as: :turbo_stream
    assert_response :success
    subject.comments.where(author_id: alice.id).order(:id).last
  end

  def test_create_list_and_edit_a_comment
    sign_in alice
    comment = create_comment('itest first ticket comment')
    assert_equal 'itest first ticket comment', comment.body
    assert_includes response.body, 'discussion_comments_count'

    get "#{base}/comments"
    assert_response :success
    assert_includes response.body, 'itest first ticket comment'

    get "#{base}/comments/#{comment.id}"
    assert_response :success
    assert_includes response.body, 'itest first ticket comment'

    get "#{base}/comments/#{comment.id}/edit"
    assert_response :success

    patch "#{base}/comments/#{comment.id}", params: { body: 'itest edited ticket comment' }, as: :turbo_stream
    assert_response :success
    assert_equal 'itest edited ticket comment', comment.reload.body
    assert_equal alice.id, comment.updated_by_id
  end

  def test_blank_comment_is_rejected
    sign_in alice
    assert_no_difference -> { ticket.comments.count } do
      post "#{base}/comments", params: { body: '   ' }, as: :turbo_stream
    end
    assert_response :unprocessable_content
  end

  def test_author_deletes_own_comment_and_others_cannot_edit_or_delete
    sign_in alice
    comment = create_comment('itest ticket comment to protect')

    sign_in bob
    get "#{base}/comments/#{comment.id}/edit"
    assert_response :forbidden
    patch "#{base}/comments/#{comment.id}", params: { body: 'itest hijack' }, as: :turbo_stream
    assert_response :forbidden
    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :forbidden
    assert_equal 'itest ticket comment to protect', comment.reload.body

    sign_in alice
    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :success
    refute Comment.exists?(comment.id)

    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :not_found
  end

  def test_team_owner_can_delete_but_not_edit_another_users_comment
    sign_in alice
    comment = create_comment('itest ticket comment for the owner')

    sign_in administrator
    patch "#{base}/comments/#{comment.id}", params: { body: 'itest owner edit' }, as: :turbo_stream
    assert_response :forbidden
    assert_equal 'itest ticket comment for the owner', comment.reload.body

    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :success
    refute Comment.exists?(comment.id)
  end

  def test_recycled_ticket_accepts_no_new_comments
    recycled = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', title: 'itest recycled')
    sign_in alice
    comment = create_comment('itest comment before recycling', subject: recycled)

    sign_in administrator
    delete "/#{team.path}/tickets/#{recycled.id}/recycle_bin"
    assert_predicate recycled.reload.deleted_at, :present?

    sign_in alice
    post "/#{team.path}/tickets/#{recycled.id}/comments", params: { body: 'itest after recycling' }, as: :turbo_stream
    assert_response :forbidden
    patch "/#{team.path}/tickets/#{recycled.id}/comments/#{comment.id}",
          params: { body: 'itest edit after recycling' }, as: :turbo_stream
    assert_response :forbidden
    assert_equal 'itest comment before recycling', comment.reload.body
    refute recycled.comments.exists?(body: 'itest after recycling')
  end

  # Ticket#link_to_commit stores "<repo_id>-<sha>"; the activity shows the
  # short sha, linked to the commit, or the bare short sha once the repo is gone
  def test_linked_commit_activity_shows_the_short_sha
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-disc-commits', user: administrator)
    sha = repo.repository.commit(repo.default_branch).id
    ticket.link_to_commit(alice, sha, repo.id)
    ticket.link_to_commit(alice, 'f' * 40, 0)
    # A commit is no record: closing by one must not break the log list either
    ticket.close_by_commit(alice, sha, 'itest closing commit', repo.id)
    assert_equal "#{repo.id}-#{sha}", ticket.operate_logs.order(:id).last.metadata&.dig('commit_sha')

    sign_in alice
    get "#{base}/activities"
    assert_response :success
    assert_select "a[href='/#{repo.namespace.path}/#{repo.path}/commit/#{sha}']", text: sha.first(8)
    assert_includes response.body, 'f' * 8
    refute_includes response.body, "#{repo.id}-#{sha}"
  end

  def test_non_members_and_unknown_tickets_are_refused
    sign_in IntegrationTests::Fixtures.create_user('itest-ticket-disc')
    get "#{base}/comments"
    assert_response :forbidden
    post "#{base}/comments", params: { body: 'itest outsider' }, as: :turbo_stream
    assert_response :forbidden
    refute ticket.comments.exists?(body: 'itest outsider')

    sign_in alice
    get "/#{team.path}/tickets/0/comments"
    assert_response :not_found
  end
end
