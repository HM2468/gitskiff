# frozen_string_literal: true

class TagsController < RepoResourceController
  before_action :require_write_access, only: [ :create, :destroy, :update_message ]

  # GET /:namespace/:repo_path/tags
  def index
    @search  = params[:q].presence
    @page    = (params[:page] || 1).to_i
    per_page = PAGE_SIZE_LG

    all_tags = @repo.repository.tags
    all_tags = all_tags.select { |t| t.name.include?(@search) } if @search.present?

    paginated  = Kaminari.paginate_array(all_tags).page(@page).per(per_page)
    @tags       = paginated
    @total_pages = paginated.total_pages
    @can_admin = can?(current_user, :push_code, @repo)
    @refs      = @repo.repository.branch_names + @repo.repository.tag_names
  end

  # POST /:namespace/:repo_path/tags
  def create
    tag_name = params[:tag_name].to_s.strip
    target   = params[:target].to_s.strip
    message  = params[:message].to_s.strip.presence

    result = Repos::Tags::CreateService.new(@repo, current_user).call(tag_name:, target:, message:)

    if result[:status] == :success
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.tags.create_success', name: tag_name)
    else
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  alert: result[:message]
    end
  end

  # DELETE /:namespace/:repo_path/tags/:tag_name
  def destroy
    tag_name = params[:tag_name].to_s.strip
    result   = Repos::Tags::DestroyService.new(@repo, current_user).call(tag_name:)

    if result[:status] == :success
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.tags.delete_success', name: tag_name)
    else
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  alert: result[:message]
    end
  end

  # PATCH /:namespace/:repo_path/tags/:tag_name/message
  def update_message
    tag_name = params[:tag_name].to_s.strip
    message  = params[:message].to_s.strip

    tag = @repo.repository.find_tag(tag_name)
    return redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                        alert: t('repos.tags.not_found') unless tag

    commit = tag.dereferenced_target
    return redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                        alert: t('repos.tags.not_found') unless commit

    @repo.repository.rm_tag(tag_name, current_user)
    new_tag = @repo.repository.add_tag(tag_name, current_user, commit.id, message.presence)

    if new_tag
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.tags.update_success', name: tag_name)
    else
      redirect_to repo_tags_path(params[:namespace], params[:repo_path]),
                  alert: t('repos.tags.update_failed')
    end
  end

  # GET /:namespace/:repo_path/tags/:tag_name/archive?fmt=zip|tar.gz
  def archive
    tag_name = params[:tag_name].to_s.strip
    format   = params[:fmt].to_s == 'tar.gz' ? 'tar.gz' : 'zip'

    tag = @repo.repository.find_tag(tag_name)
    return render_404 unless tag

    commit = tag.dereferenced_target
    return render_404 unless commit

    bucket   = Gitskiff.config.minio.buckets['code']
    minio_key = "#{bucket}/archives/#{@repo.id}/#{commit.id}.#{format}"
    client   = MinioClient.new

    unless client.object_exists?(minio_key)
      arc = Gitskiff::RepositoryArchive.new(@repo, commit.id, format)
      arc.archive unless arc.archived?

      client.upload(
        arc.archive_path,
        bucket:,
        key:    "archives/#{@repo.id}/#{commit.id}.#{format}",
        content_type: format == 'tar.gz' ? 'application/gzip' : 'application/zip'
      )
      FileUtils.rm_f(arc.archive_path)
    end

    AccessLog.create_access_async(@repo, current_user, 'download_zip')

    url = client.presigned_url(minio_key, expires_in: 300,
            response_content_disposition: "attachment; filename=\"#{arc_filename(@repo, tag_name, format)}\"")
    redirect_to url, allow_other_host: true
  end

  private

  def arc_filename(repo, tag_name, format)
    "#{repo.path_with_namespace}-#{tag_name}.#{format}".gsub('/', '-')
  end

  def require_write_access
    render_403 unless can?(current_user, :push_code, @repo)
  end
end
