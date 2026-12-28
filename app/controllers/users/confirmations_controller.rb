# frozen_string_literal: true

class Users::ConfirmationsController < Devise::ConfirmationsController
  # Resending confirmation instructions needs outgoing mail
  before_action :require_mail_enabled, only: %i[new create]

  # GET /verification/new
  def new
    super
  end

  # POST /verification
  def create
    super
  end

  # GET /verification?confirmation_token=...
  def show
    super
  end

  private

  def require_mail_enabled
    render_404 unless SystemSetting.enabled?(:mail)
  end
end
