# frozen_string_literal: true

class Api::V2::Repos::CompareController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/compare?base=&head=&straight=
  def show
    base = params.require(:base)
    head = params.require(:head)

    compare = Git::CompareService.new(@repo).call(base, head, straight: ActiveModel::Type::Boolean.new.cast(params[:straight]) || false)
    return not_found unless compare.complete?

    render_resource(compare, as: :compare)
  end
end
