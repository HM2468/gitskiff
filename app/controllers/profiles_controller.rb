# frozen_string_literal: true

class ProfilesController < ApplicationController
  before_action :authenticate_user!
  layout :profile_layout

  def update
    if current_user.update(profile_params)
      flash[:notice] = 'Profile updated successfully.'
    else
      flash[:alert] = current_user.errors.full_messages.to_sentence
    end
    redirect_to personal_home_path(namespace: current_user.username)
  end

  def upload_avatar
    if params[:file].present?
      if current_user.upload_avatar(params[:file])
        redirect_to personal_home_path(namespace: current_user.username), notice: t('profiles.show.avatar_updated')
      elsif current_user.errors[:avatar].any?
        redirect_back fallback_location: personal_home_path(namespace: current_user.username),
                      alert: current_user.errors[:avatar].first
      else
        redirect_to personal_home_path(namespace: current_user.username), alert: t('profiles.show.avatar_upload_failed')
      end
    else
      redirect_to personal_home_path(namespace: current_user.username), alert: t('profiles.show.avatar_no_file')
    end
  end

  def account_information
  end

  def notifications
  end

  def account_confirm
  end

  private

  def profile_layout
    'profile_settings'
  end

  def profile_params
    params.permit(:name)
  end
end
