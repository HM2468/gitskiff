# frozen_string_literal: true

class BlobsController < RepoResourceController
  before_action :load_blob_params

  # GET /:owner/:repo_path/blob/:blob_id
  def show
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).execute
    if result[:status] == :error
      @error = result[:message]
      render :error, status: result[:http_status] || :unprocessable_entity
      return
    end

    @blob    = result
    @summary = Repos::SummaryService.new(@repo, current_user, ref: @blob_ref || @repo.default_branch).execute

    respond_to do |fmt|
      fmt.html
      fmt.json { render json: result.except(:content, :raw_content) }
    end
  end

  # GET /:owner/:repo_path/raw/:blob_id
  def raw
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).execute
    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :not_found
      return
    end

    filename = result[:name].presence || File.basename(result[:path].to_s)

    if result[:is_binary] && !result[:is_image]
      send_data result[:raw_content].to_s,
                type: result[:mime_type] || 'application/octet-stream',
                disposition: 'inline',
                filename: filename
    else
      response.headers['Content-Disposition'] = ActionDispatch::Http::ContentDisposition.format(
        disposition: 'inline',
        filename: filename
      )
      render plain: result[:raw_content].to_s,
             content_type: result[:mime_type] || 'text/plain; charset=utf-8'
    end
  end

  private

  def load_blob_params
    @blob_id   = params[:blob_id]
    @blob_ref  = params[:ref].presence
    @blob_path = params[:path].presence
  end
end
