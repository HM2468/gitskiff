# frozen_string_literal: true

# Team-level webhooks (repo_id nil) under team settings: ticket / comment /
# sprint events; pull request and repo events belong to repo webhooks.
class TeamWebHooksController < ApplicationController
  include WebHookSettings

  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_webhook!
  before_action do
    @sidebar_tab = 'settings'
    @sub = 'web_hooks'
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_webhook!
    render_403 unless @team.setting_scope_allowed?(current_user, :webhook)
  end

  def team_path
    @team.complete_path.presence || @team.path
  end

  # WebHookSettings
  def web_hook_scope        = @team.hooks.where(repo_id: nil)
  def web_hook_owner_attrs  = {}
  def web_hook_route_prefix = 'team_settings'
  def web_hook_route_args   = [ team_path ]
end
