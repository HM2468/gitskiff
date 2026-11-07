# frozen_string_literal: true

class ProfilesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_email, only: [ :update_email_role, :resend_email, :destroy_email ]
  before_action { @sidebar_tab = 'settings' }
  layout :profile_layout

  def update
    if current_user.update(profile_params)
      flash[:notice] = t('profiles.show.profile_updated')
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
    end
    redirect_to profile_account_path(namespace: current_user.username)
  end

  def update_username
    new_username = params[:username].to_s.strip
    if current_user.update(username: new_username)
      flash[:notice] = t('profiles.account.namespace_updated')
      redirect_to profile_account_path(namespace: current_user.username)
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
      # Back to the persisted username, not the rejected one
      current_user.restore_attributes([ :username ])
      redirect_to profile_account_path(namespace: current_user.username)
    end
  end

  def upload_avatar
    if params[:file].present?
      if current_user.upload_avatar(params[:file])
        respond_to do |format|
          format.turbo_stream do
            render turbo_stream: [
              turbo_stream.replace(
                'profile-settings-avatar',
                partial: 'profiles/settings_avatar',
                locals: { user: current_user }
              ),
              turbo_stream.replace(
                'header-current-user-avatar',
                partial: 'layouts/header_avatar',
                locals: { user: current_user }
              ),
              turbo_stream.replace(
                'header-namespace-avatar',
                partial: 'layouts/header_namespace_avatar',
                locals: { subject: current_user }
              ),
              turbo_stream.update(
                'header-namespace-list',
                partial: 'shared/namespace_dropdown_list',
                locals: { namespaces: [ current_user ] + current_user.teams.order(updated_at: :desc).to_a }
              )
            ]
          end
          format.html do
            redirect_back fallback_location: profile_account_path(namespace: current_user.username),
                          notice: t('profiles.show.avatar_updated')
          end
        end
      elsif current_user.errors[:avatar].any?
        redirect_back fallback_location: profile_account_path(namespace: current_user.username),
                      alert: current_user.errors[:avatar].first
      else
        redirect_back fallback_location: profile_account_path(namespace: current_user.username),
                      alert: t('profiles.show.avatar_upload_failed')
      end
    else
      redirect_back fallback_location: profile_account_path(namespace: current_user.username),
                    alert: t('profiles.show.avatar_no_file')
    end
  end

  def account_information
    @namespace = current_user.namespace
  end

  def emails
    @emails = current_user.emails.whole.order(Arel.sql('(bits & 1) DESC'), :created_at)
    @email_limit = Email::MAX_PER_USER
  end

  def create_email
    email = current_user.emails.build(email: params[:email], state: :pending)

    if email.save
      flash[:notice] = t('profiles.emails.flash.created')
    else
      flash[:alert] = email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def update_email_role
    if @email.public_send("open_#{email_role}")
      flash[:notice] = t('profiles.emails.flash.role_updated')
    else
      flash[:alert] = @email.errors.full_messages.to_sentence.presence || t('profiles.emails.flash.role_update_failed')
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def resend_email
    if @email.resend_email
      flash[:notice] = t('profiles.emails.flash.resent')
    else
      flash[:alert] = @email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def destroy_email
    if @email.destroy
      flash[:notice] = t('profiles.emails.flash.removed')
    else
      flash[:alert] = @email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username), status: :see_other
  end

  def password
  end

  # Also completes the forced change after an admin set the password
  # (need_change_password, see ApplicationController#require_password_change).
  # The user is signed out and signs in again with the new password; sessions
  # elsewhere already end because Devise ties them to the password hash.
  def update_password
    user = current_user
    if user.update_with_password(password_params.merge(need_change_password: false))
      sign_out(user)
      redirect_to new_user_session_path, notice: t('profiles.password.updated')
    else
      flash.now[:alert] = user.errors.full_messages.to_sentence
      render :password, status: :unprocessable_entity
    end
  end

  # AI agents (MCP): capability explanation, connect instructions and the
  # account's dedicated (auto-created, edit-only) OAuth application. The MCP
  # server URL comes from OauthResources at render time.
  def mcp
    @mcp_application = current_user.oauth_applications.mcp.first
  end

  # Step-by-step connect guides for AI agent CLIs (linked from the MCP settings
  # page; opened in a new tab). Reuses the account's MCP application for the
  # "cannot self-register" section so the guide is self-contained.
  def mcp_clients
    @mcp_application = current_user.oauth_applications.mcp.first
  end

  # Saves the scope matrix of the account's dedicated MCP application (the
  # inline form on the AI agents page — the only field managed there).
  def update_mcp_app
    application = current_user.oauth_applications.mcp.first
    scopes = PersonalAccessToken.scopes_from_matrix(params.dig(:oauth_application, :scopes))

    if application.nil?
      flash[:alert] = t('profiles.oauth_applications.not_found')
    elsif application.update(scopes: scopes.join(' '))
      flash[:notice] = t('profiles.mcp.scopes_updated')
    else
      flash[:alert] = application.errors.full_messages.to_sentence
    end
    redirect_to profile_mcp_path(namespace: current_user.username)
  end

  def account_confirm
    email = current_user.emails.whole.find_by(confirmation_token: params[:confirmation_token])

    if email.blank?
      flash[:alert] = t('profiles.emails.flash.invalid_confirmation')
    elsif email.confirm!
      flash[:notice] = t('profiles.emails.flash.verified')
    else
      flash[:alert] = email.errors.full_messages.to_sentence.presence || t('profiles.emails.flash.verify_failed')
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  private

  def password_params
    params.permit(:current_password, :password, :password_confirmation)
  end

  def profile_layout
    'profile_settings'
  end

  def profile_params
    params.permit(:name, :motto)
  end

  def set_email
    @email = current_user.emails.whole.find(params[:id])
  end

  def email_role
    params[:role].to_s.presence_in(%w[primary commit security notification]) || raise(ActiveRecord::RecordNotFound)
  end
end
