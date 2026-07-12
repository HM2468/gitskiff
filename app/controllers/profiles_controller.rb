# frozen_string_literal: true

class ProfilesController < ApplicationController
  before_action :authenticate_user!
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
                'navbar-current-user-avatar',
                partial: 'layouts/navbar_avatar',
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

  def notifications
  end

  def password
  end

  def account_confirm
  end

  private

  def profile_layout
    'profile_settings'
  end

  def profile_params
    params.permit(:name, :motto)
  end
end
