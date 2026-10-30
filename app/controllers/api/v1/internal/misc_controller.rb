# frozen_string_literal: true

class Api::V1::Internal::MiscController < Api::V1::Internal::BaseController
  # GET /api/v1/internal/validate/users/:user_id
  # result: 0 = active user, 2 = not found, 3 = blocked or removed
  def validate_user
    return unless required_params!(:user_id)

    user = User.find_by(id: params[:user_id])
    return render json: { result: 2, message: 'User not found' } if user.nil?
    return render json: { result: 3, message: 'User is not active' } unless user.active?

    render json: { result: 0, username: user.username, email: user.email }
  end

  # GET /api/v1/internal/check
  def check
    render json: { api_version: 'v1', gitskiff_rev: Gitskiff::REVISION }
  end

  # POST /api/v1/internal/codes
  # TODO: depends on the removed Code model / User#codes association / gist
  # feature, none of which exist in the current architecture. Not used by
  # gitgate today — needs a real redesign, not a line-for-line port.
  def codes
    render_error('Not implemented', :not_implemented)
  end
end
