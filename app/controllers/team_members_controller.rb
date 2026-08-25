# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'members' }

  def index
    @sub = params[:sub].presence || 'all'
    @members = @team.all_team_members.includes(:user, :team_role).order(updated_at: :desc)
  end
end
