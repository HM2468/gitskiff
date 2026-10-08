# frozen_string_literal: true

# Attachments of a repo issue. Same read rules as the issue itself; uploading
# needs edit permission on it.
class Api::V2::Repos::IssueAttachmentsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::Repos::IssueScoped
  include Api::V2::Attachable

  private

  def load_attachable
    load_issue_team
    load_issue unless performed?
    @attachable = @issue
  end

  def attachable_writable? = can?(current_user, :modify_ticket, @attachable)

  def attachment_storage = { repo: @repo, team: nil }

  def attachment_location(file)
    api_v2_repo_issue_attachment_url(params[:namespace_path], params[:repo_path], @attachable.ident, file.id)
  end
end
