# frozen_string_literal: true

# Base for /api/v1/internal/* — machine-to-machine endpoints called by the
# golang components (gitgate, git-hook, gitaly) to authenticate/authorize git
# access, and by the MCP service to introspect and exchange OAuth tokens. No
# Rails user session/OAuth here.
#
# Every request must carry a valid HMAC-SHA256 signature (shared secret:
# Settings.gitskiff.internal_token) over method+path+timestamp+nonce+body,
# plus a timestamp within CLOCK_SKEW and a nonce not seen before (replay
# guard backed by Redis). See InternalSignature. Callers sign with the same
# secret and format — see golang/auth (shared package used by
# gitgate/git-hook/lfsd/mcp).
class Api::V1::Internal::BaseController < Api::V1::BaseController
  include PunditCan
  include InternalSignature

  before_action :require_internal_signature!

  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  private

  def require_internal_signature!
    error = internal_signature_error
    return true unless error

    reject_internal!(error)
  end

  def reject_internal!(message)
    render_error(message, :forbidden)
    false
  end

  # Best-effort identification of the caller, used to enrich requests that
  # can optionally be attributed to a logged-in user (e.g. authorize/access
  # falls back to SSH-key/anonymous handling in GitApi::AccessService when
  # this is nil). Not an auth gate — nothing here rejects the request.
  def current_user
    @current_user ||= (request.env['warden'].user if request.env['warden']&.authenticate?)
  end

  def required_params!(*keys)
    missing = keys.select { |k| params[k].blank? }
    return true if missing.empty?

    render_error("#{missing.join(', ')} not given", :bad_request)
    false
  end

  def not_found
    render_error('404 not found!', :not_found)
  end

  def render_error(message, status)
    render json: { message: }, status:
  end

  # GitApi::* services return a plain { result:, message:, ... } hash where
  # result == GitApi::BaseService::STATUS_SUCCESS (0) means success. This
  # mirrors what the old Grape code did with `error!(res, 403) if res[:result] != 0`.
  def render_git_api_result(result)
    render json: result, status: GitApi::BaseService.http_status_for(result[:result])
  end
end
