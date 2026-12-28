# frozen_string_literal: true

class Users::SessionsController < Devise::SessionsController
  skip_before_action :verify_authenticity_token, only: [ :create ]

  after_action :write_default_locale, only: [ :create ]

  def new
    super
  end

  def create
    super
  end

  def destroy
    super
  end

  private

  def write_default_locale
    return unless current_user
    svc = Users::LocaleService.new(current_user.id)
    svc.set(Users::LocaleService::DEFAULT_LOCALE) unless svc.exists?
  end
end
