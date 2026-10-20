# frozen_string_literal: true

require_relative '../../test_helper'

# Comments / attachments panel of a team KB document. alice (developer)
# writes the document and comments; bob (member) is neither the comment
# author nor a KB admin; administrator owns the team; outsiders are not
# team members at all.
class KnowledgeBaseDiscussionsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-kb-disc', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end

  shared_fixture(:doc) do
    IntegrationTests::Fixtures.kb_doc(team, name: "itest-kb-disc-#{SecureRandom.hex(3)}", user: alice)
  end

  def base = "/#{team.path}/kb/docs/#{doc.id}"

  def create_comment(body)
    post "#{base}/comments", params: { body: }, as: :turbo_stream
    assert_response :success
    doc.comments.where(author_id: alice.id).order(:id).last
  end

  def test_create_list_and_edit_a_comment
    sign_in alice
    comment = create_comment('itest first kb comment')
    assert_equal 'itest first kb comment', comment.body
    assert_includes response.body, 'discussion_comments_count'

    get "#{base}/comments"
    assert_response :success
    assert_includes response.body, 'itest first kb comment'

    get "#{base}/comments/#{comment.id}/edit"
    assert_response :success

    patch "#{base}/comments/#{comment.id}", params: { body: 'itest edited kb comment' }, as: :turbo_stream
    assert_response :success
    assert_equal 'itest edited kb comment', comment.reload.body
    assert_equal alice.id, comment.updated_by_id
  end

  def test_blank_comment_is_rejected
    sign_in alice
    assert_no_difference -> { doc.comments.count } do
      post "#{base}/comments", params: { body: '   ' }, as: :turbo_stream
    end
    assert_response :unprocessable_content
  end

  def test_author_deletes_own_comment_and_others_cannot_edit_or_delete
    sign_in alice
    comment = create_comment('itest kb comment to protect')

    sign_in bob
    get "#{base}/comments/#{comment.id}/edit"
    assert_response :forbidden
    patch "#{base}/comments/#{comment.id}", params: { body: 'itest hijack' }, as: :turbo_stream
    assert_response :forbidden
    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :forbidden
    assert_equal 'itest kb comment to protect', comment.reload.body

    sign_in alice
    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :success
    refute Comment.exists?(comment.id)

    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :not_found
  end

  def test_team_owner_can_delete_any_comment
    sign_in alice
    comment = create_comment('itest kb comment for the owner')

    sign_in administrator
    delete "#{base}/comments/#{comment.id}", as: :turbo_stream
    assert_response :success
    refute Comment.exists?(comment.id)
  end

  def test_attachments_upload_and_delete
    sign_in alice
    file = upload_file('itest kb attachment', filename: 'itest-notes.txt', content_type: 'text/plain')
    assert_difference -> { doc.attach_files.count }, 1 do
      post "#{base}/attachments", params: { files: [ file ] }, as: :turbo_stream
    end
    assert_response :success
    attachment = doc.attach_files.order(:id).last

    get "#{base}/attachments"
    assert_response :success
    assert_includes response.body, 'itest-notes.txt'

    delete "#{base}/attachments/#{attachment.id}", as: :turbo_stream
    assert_response :success
    refute AttachFile.exists?(attachment.id)
  end

  def test_non_members_and_unknown_docs_are_refused
    sign_in IntegrationTests::Fixtures.create_user('itest-kb-disc')
    get "#{base}/comments"
    assert_response :forbidden
    post "#{base}/comments", params: { body: 'itest outsider' }, as: :turbo_stream
    assert_response :forbidden
    refute doc.comments.exists?(body: 'itest outsider')

    sign_in alice
    get "/#{team.path}/kb/docs/0/comments"
    assert_response :not_found
  end
end
