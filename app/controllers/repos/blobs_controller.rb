# frozen_string_literal: true

class Repos::BlobsController < Repos::BaseController
  before_action :load_blob_params, except: [ :new, :create, :upload, :commit_upload ]
  before_action :require_write_access, only: [ :new, :create, :upload, :commit_upload ]

  MAX_UPLOAD_SIZE = 100.megabytes

  # GET /:namespace/:repo_path/new_file
  def new
    @ref = params[:ref].presence || @repo.default_branch
    @file_content = @repo.init_readme_content(I18n.locale.to_s) if params[:file_path] == 'README.md'
  end

  # GET /:namespace/:repo_path/upload_files
  def upload
    @ref = @repo.default_branch
  end

  # POST /:namespace/:repo_path/upload_files
  def commit_upload
    attach_file_ids = Array(params[:attach_file_ids]).map(&:to_i).reject(&:zero?)

    if attach_file_ids.empty?
      flash.now[:alert] = t('repos.blob.upload_no_files')
      @ref = params[:branch_name].presence || @repo.default_branch
      render :upload, status: :unprocessable_entity
      return
    end

    attach_files = AttachFile.where(id: attach_file_ids,
                                    user_id: current_user.id, repo_id: @repo.id)

    if attach_files.empty?
      flash.now[:alert] = t('repos.blob.upload_no_files')
      @ref = params[:branch_name].presence || @repo.default_branch
      render :upload, status: :unprocessable_entity
      return
    end

    minio = MinioClient.new
    actions = attach_files.map do |af|
      # af.url is the full MinIO URL; extract "bucket/key" path for download
      minio_path = URI.parse(af.url).path.delete_prefix('/')
      result = minio.download(minio_path)
      raise "Failed to read staged file: #{af.name}" unless result[:status]

      content = result[:result].read
      result[:result].close!
      { action: :create, file_path: af.name, content: }
    end

    commit_message = params[:commit_message].presence ||
                     t('repos.blob.upload_commit_message_default', count: actions.size)

    result = Repos::Filex::MultiService.new(@repo, current_user, {
      actions:,
      commit_message:,
      branch_name:    params[:branch_name].presence || @repo.default_branch
    }).call

    if result[:status] == :success
      Files::CleanupUploadsJob.deregister(current_user.id, 'Repo', @repo.id, attach_files.pluck(:id))
      Files::DestroyAttachmentsJob.perform_later(
        attach_files.pluck(:id),
        attach_files.pluck(:remote_file_name).compact
      )
      redirect_to repo_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.blob.upload_success', count: actions.size)
    else
      @ref = params[:branch_name].presence || @repo.default_branch
      flash.now[:alert] = result[:message]
      render :upload, status: :unprocessable_entity
    end
  rescue StandardError => e
    @ref = params[:branch_name].presence || @repo.default_branch
    flash.now[:alert] = e.message
    render :upload, status: :unprocessable_entity
  end

  # POST /:namespace/:repo_path/files
  def create
    result = Repos::Filex::CreateService.new(@repo, current_user, create_params).call
    if result[:status] == :success
      commit_sha = result.payload[:result]
      blob_sha   = @repo.repository.blob_at(commit_sha, create_params[:file_path])&.id || commit_sha
      redirect_to repo_blob_path(params[:namespace], params[:repo_path], blob_sha,
                                 ref: create_params[:branch_name], path: create_params[:file_path]),
                  notice: t('repos.blob.create_success')
    else
      @ref = create_params[:branch_name].presence || @repo.default_branch
      flash.now[:alert] = result[:message]
      render :new, status: :unprocessable_entity
    end
  end

  # GET /:namespace/:repo_path/blob/:blob_id
  def show
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).call
    if result[:status] == :error
      @error = result[:message]
      render :error, status: result[:http_status] || :unprocessable_entity
      return
    end

    @blob    = result.payload
    @search_mark = code_search_mark
    @summary = Repos::SummaryService.new(@repo, current_user, ref: @blob_ref || @repo.default_branch).call
    @lfs_files_count = Repos::LfsObjectsService.new(@repo).pointer_count(@blob_ref || @repo.default_branch)

    respond_to do |fmt|
      fmt.html
      fmt.json { render json: result.payload.except(:content, :raw_content, :raw_data) }
    end
  end

  # GET /:namespace/:repo_path/blob/:blob_id/edit
  def edit
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).call
    if result[:status] == :error
      @error = result[:message]
      render :error, status: result[:http_status] || :unprocessable_entity
      return
    end

    unless result.payload[:file_type] == 'text'
      redirect_to repo_blob_path(params[:namespace], params[:repo_path], @blob_id,
                                 ref: @blob_ref, path: @blob_path),
                  alert: t('repos.blob.edit_not_supported')
      return
    end

    @blob = result.payload
  end

  # POST /:namespace/:repo_path/blob/:blob_id/preview
  def preview
    content  = params[:content].to_s
    filename = params[:filename].to_s.presence || 'file'
    html     = Gitskiff::Highlight.highlight(filename, content, line_numbers: true)
    render html: "<div class='blob-code-view overflow-x-auto text-sm font-mono'><div class='highlight'>#{html}</div></div>".html_safe
  end

  # PATCH /:namespace/:repo_path/blob/:blob_id
  def update
    result = Repos::Filex::UpdateService.new(@repo, current_user, update_params).call
    if result[:status] == :success
      commit_sha = result.payload[:result]
      blob_sha   = @repo.repository.blob_at(commit_sha, update_params[:file_path])&.id || commit_sha
      redirect_to repo_blob_path(params[:namespace], params[:repo_path], blob_sha,
                                 ref: update_params[:branch_name], path: update_params[:file_path]),
                  notice: t('repos.blob.update_success')
    else
      redirect_to repo_blob_edit_path(params[:namespace], params[:repo_path], @blob_id,
                                      ref: @blob_ref, path: @blob_path),
                  alert: result[:message]
    end
  end

  # GET /:namespace/:repo_path/raw/:blob_id
  def raw
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).call
    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :not_found
      return
    end

    filename = result.payload[:name].presence || File.basename(result.payload[:path].to_s)
    data = result.payload[:raw_data]

    if result.payload[:is_binary] && !result.payload[:is_image]
      send_data(data.to_s,
                type: result.payload[:mime_type] || 'application/octet-stream',
                disposition: 'inline',
                filename:)
    else
      response.headers['Content-Disposition'] = ActionDispatch::Http::ContentDisposition.format(
        disposition: 'inline',
        filename:
      )
      render plain: data.to_s,
             content_type: result.payload[:mime_type] || 'text/plain; charset=utf-8'
    end
  end

  # GET /:namespace/:repo_path/lfs/:oid/download?filename=
  # The file is named after the pointer's path on a branch, falling back to
  # the oid. lfsd turns the name into the download's disposition: streamed
  # bodies carry it, and a presigned object store has it signed into the URL
  # it redirects to.
  def download_lfs
    oid = params[:oid].to_s
    return head :bad_request unless oid.match?(Gitskiff::Regex::SHA256_HEX)

    # A nested ?filename[]=… param is not a name: it falls back to the oid.
    requested = params[:filename].is_a?(String) ? params[:filename] : ''
    filename = File.basename(requested.presence || oid)
    response = Repos::LfsObjectsService.new(@repo).download(oid, filename:)
    if response.redirect? && response.headers['location'].present?
      redirect_to response.headers['location'], allow_other_host: true
    elsif response.code == 200
      send_data response.body,
                filename:,
                type: response.headers['content-type'] || 'application/octet-stream',
                disposition: 'attachment'
    else
      head response.code
    end
  rescue StandardError => e
    Gitskiff::AppLogger.error("repos/blobs#download_lfs: #{e.message}")
    head :bad_gateway
  end

  private

  # The code search hit a result link opens the file on (?q=&case_sensitive=)
  def code_search_mark
    query = params[:q].strip if params[:q].is_a?(String) && params[:q].valid_encoding?
    return if query.blank? || query.length > Repos::CodeSearchService::MAX_QUERY_LENGTH

    { text: query, case_sensitive: params[:case_sensitive] != '0' }
  end

  def load_blob_params
    @blob_id   = params[:blob_id]
    @blob_ref  = params[:ref].presence
    @blob_path = params[:path].presence
  end

  def create_params
    {
      file_path:      params[:file_path],
      file_content:   params[:file_content].to_s.gsub("\r\n", "\n"),
      commit_message: params[:commit_message],
      branch_name:    params[:branch_name]
    }
  end

  def update_params
    content = normalize_line_endings(params[:file_content].to_s)
    {
      file_path:       params[:file_path],
      file_content:    content,
      commit_message:  params[:commit_message],
      last_commit_sha: params[:last_commit_sha],
      branch_name:     params[:branch_name]
    }
  end

  def require_write_access
    render_403 unless can?(current_user, :push_code, @repo)
  end

  def normalize_line_endings(content)
    original = @repo.repository.raw_repository.blob_raw(@blob_id)&.data.to_s
    lf_content = content.gsub("\r\n", "\n")
    original&.include?("\r\n") ? lf_content.gsub("\n", "\r\n") : lf_content
  rescue StandardError
    content.gsub("\r\n", "\n")
  end
end
