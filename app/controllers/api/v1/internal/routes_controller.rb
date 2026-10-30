# frozen_string_literal: true

# GET /api/v1/internal/route/*, /api/v1/internal/subversion/route/* — resolves a
# repo path to its storage location, used by gitgate to route git operations.
class Api::V1::Internal::RoutesController < Api::V1::Internal::BaseController
  # GET /api/v1/internal/route/:owner/*repo
  def show
    pwn = "#{params[:owner]}/#{params[:repo]}"
    result = GitApi::RouteService.new(pwn).call

    render_git_api_result(result)
  end

  # GET /api/v1/internal/subversion/route/:owner/*repo
  def subversion
    return unless required_params!(:owner, :repo)

    pwn = "#{params[:owner]}/#{params[:repo]}"
    result = GitApi::SubversionRouteService.new(pwn).call

    render_git_api_result(result)
  end
end
