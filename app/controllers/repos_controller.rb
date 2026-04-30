# frozen_string_literal: true

class ReposController < RepoResourceController
  before_action :set_ref_and_path, only: [ :show, :tree, :logs_tree ]
  before_action :load_blob_params, only: [ :blob, :raw ]

  # GET /:owner/:repo_path
  def show
    result = Repos::SummaryService.new(@repo, current_user, ref: @ref).execute
    @summary = result

    if @repo.empty_repo?
      render :empty and return
    end

    tree_result = Repos::TreeService.new(@repo, current_user, ref_and_path: @ref).execute
    if tree_result[:status] == :error
      @error = tree_result[:message]
      render :error, status: tree_result[:http_status] || :unprocessable_entity
      return
    end

    @tree = tree_result
    respond_to do |fmt|
      fmt.html
      fmt.json { render json: tree_result }
    end
  end

  # GET /:owner/:repo_path/tree/*ref_and_path
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path: params[:ref_and_path]).execute
    if result[:status] == :error
      @error = result[:message]
      respond_to do |fmt|
        fmt.html { render :error, status: result[:http_status] || :unprocessable_entity }
        fmt.json { render json: { error: result[:message] }, status: result[:http_status] || :unprocessable_entity }
      end
      return
    end
    @tree = result
    @summary = Repos::SummaryService.new(@repo, current_user, ref: result[:ref]).execute
    respond_to do |fmt|
      fmt.html { render :show }
      fmt.json { render json: result }
    end
  end

  # GET /:owner/:repo_path/files/search?ref=...&q=...
  # GET /:owner/:repo_path/commits/*ref
  def commits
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

    # contributors for author filter dropdown (top 20 by recent commit)
    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    # pre-fetch users by email to avoid N+1 and power avatar display
    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  def files_search
    ref   = params[:ref].presence || @repo.default_branch
    query = params[:q].to_s.strip

    return render json: { files: [] } if query.blank?

    # One Gitaly call returns all blobs and trees with path + id.
    # Match against the full path, then rank by match position (name > prefix > anywhere).
    pattern = Regexp.new(Regexp.escape(query), Regexp::IGNORECASE)
    entries = @repo.repository.raw_repository.ls_tree(ref, recursive: true, trees: true)
                   .select { |e| e.path.to_s =~ pattern }

    # Rank: 0 = name exact, 1 = name contains, 2 = path contains
    ranked = entries.sort_by do |e|
      name = File.basename(e.path.to_s)
      if name.downcase == query.downcase then 0
      elsif name =~ pattern             then 1
      else                                   2
      end
    end

    files = ranked.first(50).map do |e|
      { path: e.path.to_s, blob_id: e.id, type: e.type.to_s }
    end

    render json: { files: files }
  end

  # GET /:owner/:repo_path/refs?type=branches|tags&q=filter
  def refs
    default_branch = @repo.default_branch

    if params[:type] == 'tags'
      tags = @repo.repository.tags
      q    = params[:q].to_s.strip.downcase
      tags = tags.select { |t| t.name.downcase.include?(q) } if q.present?

      render json: {
        type:           'tags',
        default_branch:,
        refs:           tags.map { |t|
          commit = t.dereferenced_target
          {
            name:           t.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    else
      result  = Branches::ListService.new(@repo, current_user).execute(
        scope:   'all',
        search:  params[:q].to_s.presence,
        page:    1,
        per_page: 100
      )

      render json: {
        type:           'branches',
        default_branch:,
        refs:           result[:branches].map { |b|
          commit = b.commit
          {
            name:           b.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    end
  end

  # GET /:owner/:repo_path/branches
  def branches
    @tab    = params[:tab].presence_in(%w[overview yours active stale all]) || 'overview'
    @search = params[:q].presence
    @page   = (params[:page] || 1).to_i
    per_page = 25

    finder   = BranchesFinder.new(@repo.repository, { search: @search, sort: 'updated_desc' })
    by_state = finder.fetch_branches_by_state

    @default_branch_obj = by_state['all'].find { |b| b.name == @repo.default_branch }

    if @tab == 'overview'
      @active_branches = by_state['active'].reject { |b| b.name == @repo.default_branch }.first(10)
      @stale_branches  = by_state['stale'].first(5)
      visible_branches = ([@default_branch_obj] + @active_branches + @stale_branches).compact
      @total_pages     = 1
    else
      raw_branches = case @tab
        when 'yours'
          current_user ? by_state['all'].select { |b| b.dereferenced_target&.author_email == current_user.email } : []
        when 'active'
          by_state['active'].reject { |b| b.name == @repo.default_branch }
        when 'stale'
          by_state['stale']
        else
          by_state['all'].reject { |b| b.name == @repo.default_branch }
        end
      paginated        = Kaminari.paginate_array(raw_branches).page(@page).per(per_page)
      @branches        = paginated
      @total_pages     = paginated.total_pages
      visible_branches = ([@default_branch_obj] + @branches.to_a).compact
    end

    @counts = {
      yours:  current_user ? by_state['all'].count { |b| b.dereferenced_target&.author_email == current_user.email } : 0,
      active: by_state['active'].count,
      stale:  by_state['stale'].count,
      all:    by_state['all'].count
    }

    branch_names = visible_branches.map(&:name)
    @open_prs_by_branch = @repo.pull_requests.opened
                               .where(source_branch: branch_names)
                               .index_by(&:source_branch)

    emails = visible_branches.map { |b| b.dereferenced_target&.author_email }.compact.uniq
    @branch_users_by_email = User.where(email: emails).index_by(&:email)

    default_sha = @repo.repository.find_branch(@repo.default_branch)&.target
    @diverge_by_branch = {}
    if default_sha
      visible_branches.each do |b|
        next if b.name == @repo.default_branch
        branch_sha = b.dereferenced_target&.id
        next unless branch_sha
        behind, ahead = @repo.repository.diverging_commit_count(default_sha, branch_sha)
        @diverge_by_branch[b.name] = [behind, ahead]
      rescue => e
        @diverge_by_branch[b.name] = [nil, nil]
      end
    end

    # all branch names for the new-branch modal source selector
    @all_branch_names = by_state['all'].map(&:name)
  end

  # POST /:owner/:repo_path/branches
  def create_branch
    branch_name = params[:branch_name].to_s.strip
    source_ref  = params[:source_ref].to_s.strip.presence || @repo.default_branch

    result = Branches::CreateService.new(@repo, current_user).execute(branch_name, source_ref)

    if result[:status] == :success
      redirect_to repo_branches_path(params[:owner], params[:repo_path]),
                  notice: t('repos.branches.create_success', name: branch_name)
    else
      redirect_to repo_branches_path(params[:owner], params[:repo_path]),
                  alert: result[:message]
    end
  end

  # DELETE /:owner/:repo_path/branches/:branch_name
  def delete_branch
    branch_name = params[:branch_name].to_s.strip

    result = Branches::DeleteService.new(@repo, current_user).execute(branch_name)

    if result[:status] == :success
      redirect_to repo_branches_path(params[:owner], params[:repo_path]),
                  notice: t('repos.branches.delete_success', name: branch_name)
    else
      redirect_to repo_branches_path(params[:owner], params[:repo_path]),
                  alert: result[:message]
    end
  end

  # GET /:owner/:repo_path/blob/:blob_id?ref=...&path=...
  def blob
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

    if result[:is_binary] && !result[:is_image]
      send_data result[:raw_content].to_s,
                type: result[:mime_type] || 'application/octet-stream',
                disposition: 'inline',
                filename: result[:name]
    else
      render plain: result[:raw_content].to_s,
             content_type: result[:mime_type] || 'text/plain; charset=utf-8'
    end
  end

  # GET /:owner/:repo_path/logs_tree/*ref_and_path
  def logs_tree
    result = Repos::LogsTreeService.new(
      @repo, current_user,
      ref_and_path: params[:ref_and_path],
      offset:       params[:offset].to_i
    ).execute

    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :unprocessable_entity
      return
    end

    render json: RepoLogsTreeSerializer.new(result).as_json
  end

  private

  def load_repo
    @repo = Repo.find_with_namespace("#{params[:owner]}/#{params[:repo_path]}")

    unless @repo
      render_404 and return
    end

    unless @repo.visibility_public? || can?(current_user, :read, @repo)
      logged_in? ? render_403 : login_required
      nil
    end
  end

  def set_ref_and_path
    @ref = params[:ref] || @repo.default_branch
  end

  def load_blob_params
    @blob_id   = params[:blob_id]
    @blob_ref  = params[:ref].presence
    @blob_path = params[:path].presence
  end
end
