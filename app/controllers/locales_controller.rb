# frozen_string_literal: true

class LocalesController < ApplicationController
  before_action :authenticate_user!

  def update
    locale = params[:locale].to_s
    if UserLocaleService::AVAILABLE_LOCALES.include?(locale)
      UserLocaleService.new(current_user.id).set(locale)
      head :ok
    else
      head :unprocessable_entity
    end
  end
end
