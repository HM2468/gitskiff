# frozen_string_literal: true

class CommitsController < RepoResourceController
  before_action :set_ref, only: [ :index ]

  # GET /:owner/:repo_path/commit/:sha
  def show
    @commit = @repo.repository.commit(params[:sha])
    return render_404 unless @commit

    @diffs      = @commit.diffs(@repo, expanded: true)
    @diff_files = @diffs.diff_files
    @diff_view  = params[:view].presence&.to_sym || :unified
    @diff_view  = :unified unless %i[unified split].include?(@diff_view)
  end

  # GET /:owner/:repo_path/commits/*ref
  def index
    @ref        = params[:ref].presence || @repo.default_branch
    @page       = (params[:page] || 1).to_i
    per_page    = 35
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

    count_opts = { ref: @ref, author: @author, after: after_time, before: before_time }.compact
    total_count  = @repo.repository.raw_repository.count_commits(count_opts)
    @total_pages = [(total_count.to_f / per_page).ceil, 1].max

    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  private

  def set_ref
    @ref = params[:ref].presence || @repo.default_branch
  end
end
