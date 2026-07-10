# frozen_string_literal: true

class CommitsController < RepoResourceController
  before_action :set_ref_and_branches, only: [ :index ]

  # GET /:namespace/:repo_path/commit/:sha
  def show
    @commit = @repo.repository.commit(params[:sha])
    return render_404 unless @commit

    @diffs      = @commit.diffs(@repo, expanded: true)
    @diff_files = @diffs.diff_files
    @diff_view  = params[:view].presence&.to_sym || :unified
    @diff_view  = :unified unless %i[unified split].include?(@diff_view)
    @commit_branches = @repo.repository.branch_names_contains_sha(@commit.sha)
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
    @ref        = params[:ref].presence || @repo.default_branch
    @page       = (params[:page] || 1).to_i
    per_page    = PAGE_SIZE_XL
    @author     = params[:author].presence
    @since      = params[:since].presence
    @until      = params[:until].presence

    after_time  = @since.present? ? (Time.zone.parse(@since) rescue nil) : nil
    before_time = @until.present? ? (Time.zone.parse(@until).end_of_day rescue nil) : nil

    filter_opts = {
      limit:  per_page,
      offset: (@page - 1) * per_page,
      author: @author,
      after:  after_time,
      before: before_time
    }.compact

    @commits = @repo.repository.commits(@ref, **filter_opts) || []

    count_opts     = { ref: @ref, author: @author, after: after_time, before: before_time }.compact
    filtered_count = @repo.repository.raw_repository.count_commits(count_opts)
    @total_pages   = [ (filtered_count.to_f / per_page).ceil, 1 ].max
    @commits_total = @repo.repository.raw_repository.count_commits(ref: @ref)

    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  private

  def set_ref_and_branches
    @ref = params[:ref].presence || @repo.default_branch
    @branches = @repo.repository.branch_names
  end
end
