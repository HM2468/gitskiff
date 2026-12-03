# frozen_string_literal: true

# One-click email unsubscribe from notification mails. The signed token is the
# only credential, so no login is needed. POST also serves RFC 8058
# List-Unsubscribe-Post requests from mail clients, which carry no CSRF token.
class NotificationUnsubscribesController < ApplicationController
  skip_forgery_protection only: :create
  skip_before_action :authenticate_user!
  before_action :resolve_token
  layout 'devise'

  def show
  end

  def create
    EventBus::Preferences::UserSettings.new(@user).unsubscribe!(@event_key)
    @unsubscribed = true
    render :show
  end

  private

  def resolve_token
    @user, @event_key = EventBus::Preferences::UnsubscribeToken.resolve(params[:token])
    render :invalid, status: :not_found unless @user && EventBus::Preferences::UnsubscribeToken.available?(@event_key)
  end
end
