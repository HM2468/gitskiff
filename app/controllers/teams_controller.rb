# frozen_string_literal: true

class TeamsController < ApplicationController
  before_action :authenticate_user!

  # GET /teams
  def index
    teams = current_user.teams.reorder(updated_at: :desc).page(page_param).per(per_page_param)
    render json: {
      items: TeamSerializer.new(teams).as_json.map(&:deep_stringify_keys)
    }
  end
end
