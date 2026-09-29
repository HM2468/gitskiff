# frozen_string_literal: true

# Loads @team from /teams/:team_namespace (team path). Non-members answer 404 so team
# existence is not leaked.
module Api::V2::TeamScoped
  extend ActiveSupport::Concern

  included do
    before_action :load_team
  end

  private

  def load_team
    @team = Team.find_by(path: params[:team_namespace])
    not_found unless @team && current_user.in_the_team?(@team)
  end
end
