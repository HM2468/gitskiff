# frozen_string_literal: true

class Repos::TreesController < Repos::BaseController
  before_action :set_ref_and_path, only: [ :show, :tree ]
  # The summary, the file list and the LFS count all resolve the same ref.
  # These pages only read, so one FindCommit per ref name serves the request.
  around_action :cache_ref_names, only: [ :show, :tree ]

  # GET /:namespace/:repo_path
  def show
    result = Repos::SummaryService.new(@repo, current_user, ref: @ref).call
    @summary = result

    if @repo.empty_repo?
      render :empty and return
    end

    tree_result = Repos::TreeService.new(@repo, current_user, ref_and_path: @ref).call
    if tree_result[:status] == :error
      @error = tree_result[:message]
      render :error, status: tree_result[:http_status] || :unprocessable_entity
      return
    end

    @tree = tree_result.payload
    # Count beside the ref bar's LFS files entry, for the ref shown
    @lfs_files_count = Repos::LfsObjectsService.new(@repo).pointer_count(tree_result.payload[:ref])
    respond_to do |fmt|
      fmt.html
      fmt.json { render json: tree_result.payload }
    end
  end

  # GET /:namespace/:repo_path/tree/*ref_and_path
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path: params[:ref_and_path]).call
    if result[:status] == :error
      @error = result[:message]
      respond_to do |fmt|
        fmt.html { render :error, status: result[:http_status] || :unprocessable_entity }
        fmt.json { render json: { error: result[:message] }, status: result[:http_status] || :unprocessable_entity }
      end
      return
    end
    @tree = result.payload
    @summary = Repos::SummaryService.new(@repo, current_user, ref: result.payload[:ref]).call
    @lfs_files_count = Repos::LfsObjectsService.new(@repo).pointer_count(result.payload[:ref])
    respond_to do |fmt|
      fmt.html { render :show }
      fmt.json { render json: result.payload }
    end
  end

  # GET /:namespace/:repo_path/files/search?ref=...&q=...
  def files_search
    result = Repos::FilesSearchService.new(@repo, current_user, ref: params[:ref], q: params[:q]).call
    render json: result.payload
  end

  # GET /:namespace/:repo_path/refs?type=branches|tags&q=filter
  def refs
    result = Repos::RefsService.new(@repo, current_user, type: params[:type], q: params[:q]).call
    render json: result.payload
  end

  # GET /:namespace/:repo_path/logs_tree/*ref_and_path
  def logs_tree
    result = Repos::LogsTreeService.new(
      @repo, current_user,
      ref_and_path: params[:ref_and_path],
      offset:       params[:offset].to_i
    ).call

    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :unprocessable_entity
      return
    end

    render json: RepoLogsTreeSerializer.new(result.payload).as_json
  end

  private

  def cache_ref_names(&)
    Gitaly::Client.allow_ref_name_caching(&)
  end

  def set_ref_and_path
    @ref = params[:ref] || @repo.default_branch
  end
end
