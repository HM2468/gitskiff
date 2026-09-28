# frozen_string_literal: true

class Api::V2::Repos::BranchesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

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
end
