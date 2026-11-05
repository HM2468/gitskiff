# frozen_string_literal: true

# The applications settings page, /:namespace/settings/applications: managed
# (owned) OAuth applications above, applications the user granted access to
# below. Revoking a grant drops every token and pending authorization code of
# the application for this user.
class AuthorizedApplicationsController < ApplicationController
  layout 'profile_settings'

  include OauthApplicationsPage

  before_action :authenticate_user!
  before_action { @sidebar_tab = 'settings' }

  def index
    load_managed_applications
    load_authorized_grants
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
