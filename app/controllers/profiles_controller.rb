# frozen_string_literal: true

class ProfilesController < ApplicationController
  before_action :authenticate_user!
  layout :profile_layout

  def show
    redirect_to account_information_profile_path
  end

  def update
    if current_user.update(profile_params)
      flash[:notice] = 'Profile updated successfully.'
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
    end

    redirect_to account_information_profile_path
  end

  def upload_avatar
    if params[:file].present?
      if current_user.upload_avatar(params[:file])
        redirect_to account_information_profile_path, notice: t('profiles.show.avatar_updated')
      elsif current_user.errors[:avatar].any?
        redirect_back fallback_location: account_information_profile_path,
                      alert: current_user.errors[:avatar].first
      else
        redirect_to account_information_profile_path, alert: t('profiles.show.avatar_upload_failed')
      end
    else
      redirect_to account_information_profile_path, alert: t('profiles.show.avatar_no_file')
    end
  end

  def update_username
    if current_user.update(username: params[:username])
      flash[:notice] = 'Username updated.'
      redirect_to "/#{current_user.username}/dashboard"
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
      redirect_to account_information_profile_path
    end
  end

  def account_information
  end

  def sshkeys
    @keys     = current_user.keys.where(type: nil).order(created_at: :desc)
    @key      = Key.new
    @gpg_keys = current_user.gpg_keys.with_subkeys.order(created_at: :desc)
    @gpg_key  = GpgKey.new
  end

  def notifications
  end

  def applications
  end

  private

  def profile_layout
    'profile_settings'
  end

  def profile_params
    params.permit(:name)
  end
end
