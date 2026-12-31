# frozen_string_literal: true

class QuickNavigationMenuController < ApplicationController
  def show
    no_store
    @repos, @teams = RecentNavigation.new(current_user).entries
    render layout: false
  end

  def create
    ids = params.permit(:repo_id, :team_id)
    RecentNavigation.new(current_user).record(repo_id: ids[:repo_id], team_id: ids[:team_id])
    head :no_content
  end
end
