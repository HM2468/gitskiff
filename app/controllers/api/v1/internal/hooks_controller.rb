# frozen_string_literal: true

# POST /api/v1/internal/hook/* and related git-receive hook side-effects.
class Api::V1::Internal::HooksController < Api::V1::Internal::BaseController
  # POST /api/v1/internal/check-blob-block
  def check_blob_block
    return unless required_params!(:pwn, :blob_oid, :blob_path, :blob_size, :commit_id)

    result = GitApi::CheckBlobService.new(
      params[:pwn],
      blob_oid: params[:blob_oid],
      blob_path: params[:blob_path],
      blob_size: params[:blob_size],
      commit_id: params[:commit_id]
    ).call

    render_git_api_result(result)
  end
end
