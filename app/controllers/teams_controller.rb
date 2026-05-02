# frozen_string_literal: true

class TeamsController < ApplicationController
  before_action :authenticate_user!

  # GET /teams
  def index
    teams = current_user.teams.page(1).per(20)
    render json: {
      items: TeamSerializer.new(teams).as_json.map(&:deep_stringify_keys)
    }
  end
end
