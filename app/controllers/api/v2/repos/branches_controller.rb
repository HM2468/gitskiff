# frozen_string_literal: true

# Branch names may contain slashes, so a single branch is addressed by the
# `name` query parameter (/branch?name=) instead of a path segment.
# Protection rules are repo settings and stay Web-only.
class Api::V2::Repos::BranchesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'
  requires_scope 'repo:write', only: %i[create update destroy]

  SCOPES = %w[all active stale].freeze
  SORTS  = %w[updated_desc updated_asc name_asc name_desc].freeze

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/branches?scope=&q=&sort=
  def index
    scope = params[:scope].presence || 'all'
    return invalid_enum(:scope, SCOPES) if SCOPES.exclude?(scope)

    sort = params[:sort].presence || 'updated_desc'
    return invalid_enum(:sort, SORTS) if SORTS.exclude?(sort)

    result = Repos::Branches::ListService.new(@repo, current_user).call(
      scope:,
      search:   params[:q].to_s.strip.presence,
      sort:,
      page:     [ params[:page].to_i, DEFAULT_PAGE ].max,
      per_page: clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    )

    # The service already returns the requested page
    branches = result.payload[:branches]
    set_pagination_headers(branches)
    render_resource(branches.map { |b| BranchSerializer::Row.from(b, @repo) }, as: :branch)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/branch?name=
  def show
    name = required_name or return
    branch = @repo.repository.find_branch(name)
    return not_found unless branch

    render_branch(branch)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/branches  { name, ref }
  def create
    name = params[:name].to_s.strip
    return validation_failed('name is required', { name: [ 'is missing' ] }) if name.blank?

    result = Repos::Branches::CreateService.new(
      @repo, current_user, branch_name: name, ref: params[:ref].to_s.strip.presence || @repo.default_branch
    ).call
    return render_service_error(result) if result.error?

    render_branch(result.payload[:branch], location: branch_location(name))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/branch?name=  { new_name }
  def update
    name = required_name or return
    return unless authorize_repo!(:push_code)

    new_name = params[:new_name].to_s.strip
    return validation_failed('new_name is required', { new_name: [ 'is missing' ] }) if new_name.blank?

    result = Repos::Branches::UpdateService.new(@repo, current_user, branch_name: name).call(new_name:)
    return render_service_error(result) if result.error?

    render_branch(result.payload[:branch])
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/branch?name=
  def destroy
    name = required_name or return

    result = Repos::Branches::DeleteService.new(@repo, current_user, branch_name: name).call
    return render_service_error(result) if result.error?

    head :no_content
  end

  private

  def required_name
    name = params[:name].to_s.strip
    return name if name.present?

    validation_failed('name is required', { name: [ 'is missing' ] })
    nil
  end

  def render_branch(branch, location: nil)
    row = BranchSerializer::Row.from(branch, @repo)
    location ? render_created(row, as: :branch, location:) : render_resource(row, as: :branch)
  end

  def branch_location(name)
    api_v2_repo_branch_url(params[:namespace_path], params[:repo_path], name:)
  end
end
