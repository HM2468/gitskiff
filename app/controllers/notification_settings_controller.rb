# frozen_string_literal: true

# Personal notification settings at /:username/settings/notifications:
# an event x channel matrix over global notify_preferences.
class NotificationSettingsController < ApplicationController
  before_action :authenticate_user!
  before_action { @sidebar_tab = 'settings' }
  layout 'profile_settings'

  def show
    @settings = settings
  end

  # event_key: a Registry key, or '*' for the channel master switch
  def update
    settings.update!(params.require(:event_key), params.require(:channel),
                     ActiveModel::Type::Boolean.new.cast(params[:enabled]) || false)
    redirect_to profile_notifications_path(current_user.username), status: :see_other
  rescue EventBus::Preferences::UserSettings::InvalidCell, EventBus::Registry::UnknownEventError
    head :unprocessable_content
  end

  def reset
    settings.reset!
    redirect_to profile_notifications_path(current_user.username), status: :see_other,
                notice: t('notification_settings.reset_done')
  end

  private

  def settings
    @settings ||= EventBus::Preferences::UserSettings.new(current_user)
  end
end
