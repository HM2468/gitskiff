# frozen_string_literal: true

# The exceptions app (config.exceptions_app): renders the response for an
# exception that escaped a controller, outside development (which shows the
# debug page instead). ShowExceptions rewrites PATH_INFO to "/<status>" and
# keeps the original request method, so every method lands here.
#
# 4xx are application responses and render here, in the error layout, as
# HTML or JSON. 5xx are failures: Rails answers with the bare status and the
# gateway replaces the body with its static page (docker/nginx/errors/,
# prod env only), so a failing database or Redis cannot break the page.
class ErrorsController < ApplicationController
  PAGES = { 400 => 400, 401 => 401, 403 => 403, 404 => 404, 406 => 400, 422 => 400 }.freeze

  # The failed request may be a POST without a valid token (the 422 itself),
  # or from a user still due to change their password.
  skip_forgery_protection
  skip_before_action :require_password_change
  skip_before_action :authenticate_user!

  def show
    status = request.path_info.delete_prefix('/').to_i
    status = 500 unless status.between?(400, 599)
    return head(status) if status >= 500

    respond_to do |format|
      format.html { render template: "home/error_#{PAGES.fetch(status, 400)}", layout: 'error', status: }
      format.json { render json: { error: Rack::Utils::HTTP_STATUS_CODES[status] }, status: }
      format.any { head status }
    end
  end
end
