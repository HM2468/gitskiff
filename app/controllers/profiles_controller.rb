# frozen_string_literal: true

class ProfilesController < ApplicationController
  before_action :authenticate_user!
  layout :profile_layout

  def show
  end

  def update
    current_user.assign_attributes(profile_params)

    info = current_user.user_info || current_user.build_user_info
    info.assign_attributes(user_info_params)

    if current_user.valid? && info.valid?
      current_user.save
      info.save
      flash[:notice] = 'Profile updated successfully.'
    else
      errors = (current_user.errors.full_messages + info.errors.full_messages).uniq
      flash[:alert] = errors.to_sentence
    end

    redirect_to profile_path
  end

  def upload_avatar
    if params[:file].present?
      if current_user.upload_avatar(params[:file])
        redirect_to profile_path, notice: t('profiles.show.avatar_updated')
      elsif current_user.errors[:avatar].any?
        redirect_back fallback_location: profile_path,
                      alert: current_user.errors[:avatar].first
      else
        redirect_to profile_path, alert: t('profiles.show.avatar_upload_failed')
      end
    else
      redirect_to profile_path, alert: t('profiles.show.avatar_no_file')
    end
  end

  def update_username
    if current_user.update(username: params[:username])
      flash[:notice] = 'Username updated.'
      redirect_to "/#{current_user.username}/dashboard"
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
      redirect_to profile_path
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

  def user_info_params
    p = params.permit(user_info: [ :bio, { social_links: UserInfo::SOCIAL_KEYS } ])
    p[:user_info] || {}
  end
end
