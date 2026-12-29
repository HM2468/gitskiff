# frozen_string_literal: true

class Repos::CommitsController < Repos::BaseController
  # GET /:namespace/:repo_path/commit/:sha
  def show
    @commit = @repo.repository.commit(params[:sha])
    return render_404 unless @commit

    @base_sha   = @commit.parent_id || GitObject::EMPTY_TREE_ID
    @all_diff_files = PullRequests::DiffPreview.new(@repo, @base_sha, @commit.sha).entries
    @diff_view  = params[:view].presence&.to_sym || :unified
    @diff_view  = :unified unless %i[unified split].include?(@diff_view)
    @commit_branches = @repo.repository.recent_branch_names_containing(@commit.sha, limit: PAGE_SIZE_SM)
  end

  # GET /:namespace/:repo_path/commit_file?sha=&path=
  # Returns full file content as diff rows, preserving add/del highlighting.
  def file_content
    sha  = params[:sha].presence
    path = params[:path].presence
    return render json: { error: 'missing params' }, status: :bad_request unless sha && path

    commit = @repo.repository.commit(sha)
    return render json: { error: 'commit not found' }, status: :not_found unless commit

    diffs     = commit.diffs(@repo, expanded: true, paths: [ path ])
    diff_file = diffs.diff_files.first
    return render json: { error: 'file not found in diff' }, status: :not_found unless diff_file
    return render json: { error: 'binary file' }, status: :unprocessable_entity if diff_file.binary?

    new_blob = @repo.repository.blob_at(sha, path)
    return render json: { error: 'blob not found' }, status: :not_found unless new_blob

    render json: Git::DiffExpansionService.new(diff_file, new_blob).call
  end

  # GET /:namespace/:repo_path/commits?ref=
  def index
    @graph_view = params[:view] == 'graph'
    return graph if @graph_view

    @ref        = params[:ref].presence || @repo.default_branch
    @page       = page_param
    per_page    = PAGE_SIZE_XL
    @author     = params[:author].presence
    @since      = params[:since].presence
    @until      = params[:until].presence

    result = Repos::Commits::ListService.new(
      @repo, current_user,
      ref: @ref, author: @author, since: @since, until: @until, page: @page, per_page:
    ).call
    @commits     = result.payload[:commits]
    @total_pages = [ (result.payload[:total_count].to_f / per_page).ceil, 1 ].max
    @commits_total = @repo.repository.raw_repository.count_commits(ref: @ref)

    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  private

  def graph
    result = Repos::Commits::GraphService.new(@repo, current_user, ref: params[:ref], cursor: params[:cursor]).call
    if request.xhr? && request.format.html? && params[:cursor].present?
      return head result.http_status unless result.success?

      response.set_header('X-Commit-Graph-Has-More', result.payload[:truncated].to_s)
      response.set_header('X-Commit-Graph-Next-Cursor', result.payload[:next_cursor]) if result.payload[:truncated]
      return render partial: 'graph_rows', locals: { rows: result.payload[:commits] }
    end

    @graph = result.payload if result.success?
    @ref = @graph&.fetch(:ref) || params[:ref].presence
    @graph_error = result.message unless result.success?
    status = result.http_status
    respond_to do |format|
      format.html { render :index, status: }
      format.json { render json: @graph || { error: @graph_error }, status: }
    end
  end
end
