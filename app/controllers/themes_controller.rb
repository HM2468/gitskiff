# frozen_string_literal: true

class ThemesController < ApplicationController
  before_action :authenticate_user!

  def update
    theme = params[:theme].to_s
    if Users::ThemeService::AVAILABLE_THEMES.include?(theme)
      Users::ThemeService.new(current_user.id).set(theme)
      head :ok
    else
      head :unprocessable_entity
    end
  end
end
