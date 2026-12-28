# frozen_string_literal: true

class BlamesController < Repos::BaseController
  # GET /:namespace/:repo_path/blame?ref=&path=
  def show
    result = Repos::BlameService.new(@repo, current_user, ref: params[:ref], path: params[:path], highlight: true).call
    if result.error?
      @error = result.message
      render 'blobs/error', status: result.http_status || :unprocessable_entity
      return
    end

    @blame = result.payload
  end
end
