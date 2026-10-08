# frozen_string_literal: true

# Attachments of a release. Uploading needs push permission. The generated
# source archives (zip / tar.gz) are not exposed here.
class Api::V2::Repos::ReleaseAttachmentsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::Attachable

  private

  def load_attachable
    @attachable = @repo.releases.find(params[:id])
  end

  def attachable_files
    super.where.not(id: [ @attachable.zip_attach_file_id, @attachable.tar_gz_attach_file_id ].compact)
  end

  def attachable_writable? = can?(current_user, :push_code, @repo)

  def attachment_storage = { repo: @repo, team: nil }

  def attachment_location(file)
    api_v2_repo_release_attachment_url(params[:namespace_path], params[:repo_path], @attachable.id, file.id)
  end
end
