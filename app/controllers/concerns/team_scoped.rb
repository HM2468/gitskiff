# frozen_string_literal: true

# Controller concern for team-namespaced pages (:namespace param resolves to
# a Team). Include in controllers mounted under /:namespace/* that require
# a resolved @team and team-member access.
module TeamScoped
  extend ActiveSupport::Concern

  included do
    before_action :find_team
    before_action :authorize_team_member!
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?
    render_403
  end
end
