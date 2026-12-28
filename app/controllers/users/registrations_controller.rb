# frozen_string_literal: true

class Users::RegistrationsController < Devise::RegistrationsController
  skip_before_action :verify_authenticity_token, only: [ :create ]
  before_action :require_signup_enabled, only: %i[new create]
  before_action :configure_sign_up_params, only: [ :create ]
  before_action :configure_account_update_params, only: [ :update ]

  # GET /signup
  def new
    super
  end

  # POST /signup
  def create
    super
  end

  private

  # With outgoing mail off no confirmation mail can arrive, so the account is
  # confirmed right away
  def build_resource(hash = {})
    super
    resource.skip_confirmation! unless SystemSetting.enabled?(:mail)
  end

  # Closed sign-up: accounts are created by super admins (Admin::UsersController)
  def require_signup_enabled
    render_404 unless SystemSetting.enabled?(:signup)
  end

  def configure_sign_up_params
    devise_parameter_sanitizer.permit(:sign_up, keys: [ :username, :name ])
  end

  def configure_account_update_params
    devise_parameter_sanitizer.permit(:account_update, keys: [ :username, :name ])
  end
end
