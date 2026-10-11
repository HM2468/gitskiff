# frozen_string_literal: true

# OAuth applications the user granted access to, under
# /:namespace/settings/applications. Revoking drops every token and pending
# authorization code of the application for this user.
class AuthorizedApplicationsController < ApplicationController
  layout 'profile_settings'

  before_action :authenticate_user!
  before_action { @sidebar_tab = 'settings' }

  # One row per application: scopes merged over its tokens, latest use
  Grant = Struct.new(:application, :scopes, :authorized_at, :last_used_at)

  def index
    tokens = current_user.oauth_access_tokens.authorized.includes(:application).order(:created_at)
    @grants = tokens.group_by(&:application).map do |application, app_tokens|
      Grant.new(application, app_tokens.flat_map(&:granted_scopes).uniq,
                app_tokens.first.created_at, app_tokens.filter_map(&:last_used_at).max)
    end
    @grants.sort_by! { |grant| -(grant.last_used_at || grant.authorized_at).to_i }
  end

  def destroy
    application = OauthApplication.find_by(id: params[:id])
    if application
      OauthApplication.revoke_tokens_and_grants_for(application.id, current_user)
      Gitskiff::DangerOperationLogger.info("user #{current_user.id} revoked OAuth application #{application.id}")
      flash[:notice] = t('profiles.authorized_applications.revoked', name: application.name)
    else
      flash[:alert] = t('profiles.authorized_applications.not_found')
    end
    redirect_to profile_authorized_applications_path(namespace: current_user.username)
  end
end
