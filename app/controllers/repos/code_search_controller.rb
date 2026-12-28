# frozen_string_literal: true

# Code search inside one repository (Repos::CodeSearchService). Web only: it
# has no API endpoint.
class Repos::CodeSearchController < Repos::BaseController
  before_action :require_code_access

  # GET /:namespace/:repo_path/search?ref=&q=&case_sensitive=
  def show
    @ref = string_param(:ref) || @repo.default_branch
    @query = string_param(:q).to_s
    @case_sensitive = string_param(:case_sensitive) != '0'
    return if @query.strip.empty?

    result = Repos::CodeSearchService.new(@repo, current_user, ref: @ref, q: @query,
                                                             ignore_case: !@case_sensitive).call
    if result.success?
      @results = result.payload
    else
      @error = result.message
      render :show, status: result.http_status
    end
  end

  private

  def string_param(name)
    params[name].presence if params[name].is_a?(String)
  end

  def require_code_access
    render_403 unless can?(current_user, :download_code, @repo)
  end
end
