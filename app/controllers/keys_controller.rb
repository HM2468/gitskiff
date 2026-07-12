# frozen_string_literal: true

class KeysController < ApplicationController
  layout 'profile_settings'

  before_action :authenticate_user!
  before_action :find_key, only: [ :update, :destroy ]

  def index
    @keys     = current_user.keys.where(type: nil).order(created_at: :desc)
    @key      = Key.new
    @gpg_keys = current_user.gpg_keys.with_subkeys.order(created_at: :desc)
    @gpg_key  = GpgKey.new
  end

  def create
    if params[:gpg_key].present?
      @gpg_key = current_user.gpg_keys.build(gpg_key_params)
      if @gpg_key.save
        flash[:notice] = t('profiles.sshkeys.gpg_added')
      else
        flash[:alert] = @gpg_key.errors.full_messages.to_sentence
      end
    else
      @key = current_user.keys.build(key_params)
      if @key.save
        flash[:notice] = t('profiles.sshkeys.added')
      else
        flash[:alert] = @key.errors.full_messages.to_sentence
      end
    end
    redirect_to profile_keys_path(namespace: current_user.username)
  end

  def update
    if @key.update(key_params)
      flash[:notice] = t('profiles.sshkeys.updated')
    else
      flash[:alert] = @key.errors.full_messages.to_sentence
    end
    redirect_to profile_keys_path(namespace: current_user.username)
  end

  def destroy
    @key.destroy
    flash[:notice] = gpg_key? ? t('profiles.sshkeys.gpg_deleted') : t('profiles.sshkeys.deleted')
    redirect_to profile_keys_path(namespace: current_user.username)
  end

  private

  def find_key
    @key = gpg_key? ? current_user.gpg_keys.find(params[:id])
                    : current_user.keys.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to profile_keys_path(namespace: current_user.username), alert: t('profiles.sshkeys.not_found')
  end

  def gpg_key?
    params[:key_type] == 'gpg'
  end

  def key_params
    params.require(:key).permit(:title, :key)
  end

  def gpg_key_params
    params.require(:gpg_key).permit(:key)
  end
end
