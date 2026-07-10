# frozen_string_literal: true

class BranchesController < RepoResourceController
  # GET /:namespace/:repo_path/branches
  def index
    @tab    = params[:tab].presence_in(%w[overview yours active stale all]) || 'overview'
    @search = params[:q].presence
    @page   = (params[:page] || 1).to_i
    per_page = PAGE_SIZE_LG

    finder   = Gitskiff::BranchesQueryService.new(@repo.repository, { search: @search, sort: 'updated_desc' })
    by_state = finder.fetch_branches_by_state

    @default_branch_obj = by_state['all'].find { |b| b.name == @repo.default_branch }

    # Build a name->user_id map from DB for "yours" filtering; fallback to author_email for branches not in DB
    if current_user && @tab.in?(%w[overview yours])
      all_names = by_state['all'].map(&:name)
      @creator_user_id_by_branch = @repo.branches.without_deleted
                                        .where(name: all_names)
                                        .pluck(:name, :user_id).to_h
    else
      @creator_user_id_by_branch = {}
    end

    yours_filter = ->(b) {
      return false unless current_user
      @creator_user_id_by_branch[b.name] == current_user.id ||
        (!@creator_user_id_by_branch.key?(b.name) && b.dereferenced_target&.author_email == current_user.email)
    }

    if @tab == 'overview'
      @active_branches = by_state['active'].reject { |b| b.name == @repo.default_branch }.first(10)
      @stale_branches  = by_state['stale'].first(5)
      visible_branches = ([ @default_branch_obj ] + @active_branches + @stale_branches).compact
      @total_pages     = 1
    else
      raw_branches = case @tab
                     when 'yours'
          current_user ? by_state['all'].select(&yours_filter) : []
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
      visible_branches = ([ @default_branch_obj ] + @branches.to_a).compact
    end

    @counts = {
      yours:  current_user ? by_state['all'].count(&yours_filter) : 0,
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
        @diverge_by_branch[b.name] = [ behind, ahead ]
      rescue => e
        @diverge_by_branch[b.name] = [ nil, nil ]
      end
    end

    # all branch names for the new-branch modal source selector
    @all_branch_names = by_state['all'].map(&:name)

    render 'repos/branches'
  end

  # POST /:namespace/:repo_path/branches
  def create
    branch_name = params[:branch_name].to_s.strip
    source_ref  = params[:source_ref].to_s.strip.presence || @repo.default_branch

    result = Repos::Branches::CreateService.new(@repo, current_user, branch_name:, ref: source_ref).call

    if result.success?
      redirect_to repo_branches_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.branches.create_success', name: branch_name)
    else
      redirect_to repo_branches_path(params[:namespace], params[:repo_path]),
                  alert: result.message
    end
  end

  # DELETE /:namespace/:repo_path/branches/:branch_name
  def destroy
    branch_name = params[:branch_name].to_s.strip

    result = Repos::Branches::DeleteService.new(@repo, current_user, branch_name:).call

    if result.success?
      redirect_to repo_branches_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.branches.delete_success', name: branch_name)
    else
      redirect_to repo_branches_path(params[:namespace], params[:repo_path]),
                  alert: result.message
    end
  end
end
