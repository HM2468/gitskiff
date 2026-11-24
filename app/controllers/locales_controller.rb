# frozen_string_literal: true

class LocalesController < ApplicationController
  before_action :authenticate_user!

  def update
    locale = params[:locale].to_s
    if Users::LocaleService::AVAILABLE_LOCALES.include?(locale)
      Users::LocaleService.new(current_user.id).set(locale)
      remember_locale(locale)
      head :ok
    else
      head :unprocessable_entity
    end
  end
end
