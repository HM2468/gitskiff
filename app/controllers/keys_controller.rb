# frozen_string_literal: true

class KeysController < ApplicationController
  layout 'profile_settings'

  before_action :authenticate_user!
  before_action :find_key, only: [ :update, :destroy ]
  before_action { @sidebar_tab = 'settings' }

  def index
    prepare_key_page
    render 'profiles/sshkeys'
  end

  def create
    if key_kind == 'gpg'
      create_gpg_key
    else
      create_ssh_key
    end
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
    if @key.is_a?(GpgKey)
      @key.revoke
      flash[:notice] = t('profiles.sshkeys.gpg_deleted')
      redirect_to profile_keys_path(namespace: current_user.username, tab: 'gpg')
    else
      @key.destroy
      flash[:notice] = t('profiles.sshkeys.deleted')
      redirect_to profile_keys_path(namespace: current_user.username, tab: 'ssh')
    end
  end

  private

  def prepare_key_page(active_tab: nil)
    @active_key_tab = active_tab.presence || params[:tab].presence || key_kind
    @active_key_tab = 'ssh' unless %w[ssh gpg].include?(@active_key_tab)
    @keys     ||= current_user.keys.where(type: nil).order(created_at: :desc)
    @key      ||= Key.new
    @gpg_keys ||= current_user.gpg_keys.with_subkeys.order(created_at: :desc)
    @gpg_key  ||= GpgKey.new
  end

  def create_ssh_key
    @key = current_user.keys.build(key_params)
    if @key.save
      redirect_to profile_keys_path(namespace: current_user.username, tab: 'ssh'),
                  notice: t('profiles.sshkeys.added')
    else
      prepare_key_page(active_tab: 'ssh')
      render 'profiles/sshkeys', status: :unprocessable_entity
    end
  end

  def create_gpg_key
    @gpg_key = current_user.gpg_keys.build(gpg_key_params)
    if @gpg_key.save
      redirect_to profile_keys_path(namespace: current_user.username, tab: 'gpg'),
                  notice: t('profiles.sshkeys.gpg_added')
    else
      prepare_key_page(active_tab: 'gpg')
      render 'profiles/sshkeys', status: :unprocessable_entity
    end
  end

  def find_key
    @key = key_kind == 'gpg' ? current_user.gpg_keys.find(params[:id])
                             : current_user.keys.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    redirect_to profile_keys_path(namespace: current_user.username), alert: t('profiles.sshkeys.not_found')
  end

  def key_kind
    params[:kind].presence || params[:key_type].presence || (params[:gpg_key].present? ? 'gpg' : 'ssh')
  end

  def key_params
    params.require(:key).permit(:title, :key)
  end

  def gpg_key_params
    params.require(:gpg_key).permit(:key)
  end
end
