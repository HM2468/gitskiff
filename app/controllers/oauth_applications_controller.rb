# frozen_string_literal: true

# User-owned OAuth applications (first-party confidential clients) on the
# merged applications settings page. The raw client secret exists only in the
# create / rotate responses: it is rendered once and never stored, so those
# actions render the page instead of redirecting (AccessTokensController
# pattern). Dynamically registered agents (RFC 7591) have no owner and never
# appear here.
class OauthApplicationsController < ApplicationController
  layout 'profile_settings'

  include OauthApplicationsPage

  before_action :authenticate_user!
  before_action { @sidebar_tab = 'settings' }

  def new
    @application = OauthApplication.new
  end

  def edit
    @application = current_application
    return not_found_redirect unless @application
  end

  def create
    @application = current_user.oauth_applications.build(application_attributes)

    upload_logo_file
    if @application.errors.empty? && @application.save
      Gitskiff::DangerOperationLogger.info("user #{current_user.id} created OAuth application #{@application.id} (#{@application.scopes})")
      reveal_secret(@application, :created)
      render_oauth_page
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    application = current_application
    return not_found_redirect unless application

    application.assign_attributes(application_attributes)

    if application.save
      if logo_file.present? && !application.upload_logo(logo_file)
        flash[:alert] = t('profiles.oauth_applications.logo_invalid')
      else
        flash[:notice] = t('profiles.oauth_applications.updated')
      end
      redirect_to profile_authorized_applications_path(namespace: current_user.username)
    else
      @application = application
      render :edit, status: :unprocessable_entity
    end
  end

  # Rotating the secret immediately invalidates it for every client; all
  # issued tokens and grants (any resource owner) are revoked with it
  def rotate_secret
    application = current_application
    return not_found_redirect unless application

    application.renew_secret
    application.save!
    OauthApplication.revoke_all_tokens_and_grants(application.id)
    Gitskiff::DangerOperationLogger.info("user #{current_user.id} rotated secret of OAuth application #{application.id}; all tokens and grants revoked")
    reveal_secret(application, :rotated)
    render_oauth_page
  end

  def destroy
    application = current_application
    if application
      # Tokens and grants are removed with the application
      # (Doorkeeper dependent: :delete_all associations)
      application.destroy
      Gitskiff::DangerOperationLogger.info("user #{current_user.id} deleted OAuth application #{application.id}")
      flash[:notice] = t('profiles.oauth_applications.deleted')
    else
      flash[:alert] = t('profiles.oauth_applications.not_found')
    end
    redirect_to profile_authorized_applications_path(namespace: current_user.username)
  end

  private

  # The merged applications page (AuthorizedApplicationsController#index view)
  def render_oauth_page(status = :ok)
    load_managed_applications
    load_authorized_grants
    render 'authorized_applications/index', status:
  end

  # Owner isolation for free: only the current user's own applications
  def current_application
    current_user.oauth_applications.find_by(id: params[:id])
  end

  def reveal_secret(application, message_key)
    @raw_secret = application.plaintext_secret
    @reveal_application = application
    flash.now[:notice] = t("profiles.oauth_applications.#{message_key}")
  end

  def not_found_redirect
    flash[:alert] = t('profiles.oauth_applications.not_found')
    redirect_to profile_authorized_applications_path(namespace: current_user.username)
  end

  def application_attributes
    {
      name:        application_params[:name],
      description: application_params[:description],
      site_url:    application_params[:site_url],
      redirect_uri: redirect_uris_param,
      scopes:      PersonalAccessToken.scopes_from_matrix(application_params[:scopes]).join(' ')
    }
  end

  # URIs from the single-line input, space or comma separated, stored
  # space-joined (Doorkeeper splits stored redirect URIs on whitespace)
  def redirect_uris_param
    application_params[:redirect_uri].to_s.split(/[\s,]+/).reject(&:blank?).uniq.join(' ')
  end

  def logo_file
    params.dig(:oauth_application, :logo)
  end

  # Uploads the submitted logo file (or flags the error); a missing file on
  # create is covered by the model's presence validation. Storage hiccups
  # surface as the invalid-logo error instead of a 500.
  def upload_logo_file
    return if logo_file.blank?

    uploaded = begin
      @application.upload_logo(logo_file)
    rescue StandardError => e
      Gitskiff::AppLogger.error "OAuth application logo upload failed: #{e.message}"
      false
    end
    @application.errors.add(:logo, :invalid_logo) unless uploaded
  end

  def application_params
    params.fetch(:oauth_application, {}).permit(:name, :description, :site_url, :redirect_uri,
                                                scopes: PersonalAccessToken::RESOURCES)
  end
end
