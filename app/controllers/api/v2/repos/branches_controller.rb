# frozen_string_literal: true

class Api::V2::Repos::BranchesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  SCOPES = %w[all active stale].freeze
  SORTS  = %w[updated_desc updated_asc name_asc name_desc].freeze

  # GET /api/v2/repos/:namespace/:repo/branches?scope=&q=&sort=
  def index
    result = Repos::Branches::ListService.new(@repo, current_user).call(
      scope:    params[:scope].to_s.presence_in(SCOPES) || 'all',
      search:   params[:q].to_s.strip.presence,
      sort:     params[:sort].to_s.presence_in(SORTS) || 'updated_desc',
      page:     [ params[:page].to_i, DEFAULT_PAGE ].max,
      per_page: clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    )

    # The service already returns the requested page
    branches = result.payload[:branches]
    set_pagination_headers(branches)
    render_resource(branches.map { |b| BranchSerializer::Row.from(b, @repo) }, as: :branch)
  end
end
