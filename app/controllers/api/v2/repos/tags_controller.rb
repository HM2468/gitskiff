# frozen_string_literal: true

class Api::V2::Repos::TagsController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/tags?q=
  def index
    tags = Repos::Tags::ListService.new(@repo, current_user, search: params[:q].to_s.strip.presence).call.payload[:tags]
    page = paginate(tags)
    render_resource(page.map { |t| TagSerializer::Row.from(t, @repo) }, as: :tag)
  end
end
