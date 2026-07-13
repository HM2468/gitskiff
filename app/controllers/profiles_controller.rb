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
      flash[:notice] = t('profiles.show.username_updated')
      redirect_to profile_account_path(namespace: current_user.username)
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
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
                partial: 'layouts/header_namespace_list',
                locals: { user: current_user }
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
  end

  def emails
    @emails = current_user.emails.whole.order(Arel.sql('(bits & 1) DESC'), :created_at)
    @email_limit = Email::MAX_PER_USER
  end

  def create_email
    email = current_user.emails.build(email: params[:email], state: :pending)

    if email.save
      flash[:notice] = 'Verification email sent. Please verify it before using this address.'
    else
      flash[:alert] = email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def update_email_role
    if @email.public_send("open_#{email_role}")
      flash[:notice] = 'Email settings updated.'
    else
      flash[:alert] = @email.errors.full_messages.to_sentence.presence || 'Unable to update email settings.'
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def resend_email
    if @email.resend_email
      flash[:notice] = 'Verification email resent.'
    else
      flash[:alert] = @email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def destroy_email
    if @email.destroy
      flash[:notice] = 'Email removed.'
    else
      flash[:alert] = @email.errors.full_messages.to_sentence
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  def notifications
  end

  def password
  end

  def account_confirm
    email = current_user.emails.whole.find_by(confirmation_token: params[:confirmation_token])

    if email.blank?
      flash[:alert] = 'Invalid email confirmation link.'
    elsif email.confirm!
      flash[:notice] = 'Email verified.'
    else
      flash[:alert] = email.errors.full_messages.to_sentence.presence || 'Unable to verify email.'
    end

    redirect_to profile_emails_path(namespace: current_user.username)
  end

  # GET /:namespace/namespaces — returns all namespaces the current user can switch to
  def namespaces
    user_ns = {
      name:      current_user.name.presence || current_user.username,
      kind:      'user',
      avatar:    render_to_string(partial: 'shared/avatar', locals: { subject: current_user, size: :xs }, formats: [:html]),
      dashboard: user_dashboard_path(current_user.username)
    }

    team_ns = current_user.teams.order(updated_at: :desc).map do |team|
      ns_path = team.complete_path.presence || team.path
      {
        name:      team.name,
        kind:      'team',
        avatar:    render_to_string(partial: 'shared/avatar', locals: { subject: team, size: :xs }, formats: [:html]),
        dashboard: team_dashboard_path(ns_path)
      }
    end

    render json: { namespaces: [ user_ns ] + team_ns }
  end

  private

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
