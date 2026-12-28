# frozen_string_literal: true

class Users::PasswordsController < Devise::PasswordsController
  skip_before_action :verify_authenticity_token, only: [ :create, :update ]
  # Reset instructions go out by mail; with mail off an admin resets the password
  before_action :require_mail_enabled, only: %i[new create]

  # GET /password/new  — forget password form
  def new
    super
  end

  # POST /password  — send reset instructions
  def create
    super
  end

  # GET /password/edit?reset_password_token=...
  def edit
    super
  end

  # PUT /password  — the user then signs in with the new password
  # (config.sign_in_after_reset_password = false). A password chosen here
  # also completes a forced change.
  def update
    super do |user|
      user.update_column(:need_change_password, false) if user.errors.empty? && user.need_change_password?
    end
  end

  private

  def require_mail_enabled
    render_404 unless SystemSetting.enabled?(:mail)
  end
end
