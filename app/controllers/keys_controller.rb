# frozen_string_literal: true

class KeysController < ApplicationController
  before_action :authenticate_user!
  before_action :find_key, only: [ :destroy ]

  def create
    @key = current_user.keys.build(key_params)
    if @key.save
      flash[:notice] = t('profiles.sshkeys.added')
    else
      flash[:alert] = @key.errors.full_messages.to_sentence
    end
    redirect_to sshkeys_profile_path
  end

  def destroy
    @key.destroy
    flash[:notice] = t('profiles.sshkeys.deleted')
    redirect_to sshkeys_profile_path
  end

  private

  def find_key
    @key = current_user.keys.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to sshkeys_profile_path, alert: t('profiles.sshkeys.not_found')
  end

  def key_params
    params.require(:key).permit(:title, :key)
  end
end
