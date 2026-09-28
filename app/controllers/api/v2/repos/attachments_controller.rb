# frozen_string_literal: true

# Media for Markdown embedding (same rules as the Web editor upload).
class Api::V2::Repos::AttachmentsController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:write'

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/attachments (multipart, field `file`)
  def create
    return unless authorize_repo!(:push_code)

    result = Upload::MarkdownMediaService.new(current_user, file: params.require(:file)).call
    return validation_failed(result.message, { file: [ result.message ] }) if result.error?

    render json: result.payload, status: :created
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/attachments/:id
  def destroy
    attach_file = @repo.attach_files.find(params[:id])
    return forbidden unless attach_file.user_id == current_user.id || can?(current_user, :push_code, @repo)

    attach_file.destroy!
    head :no_content
  end
end
