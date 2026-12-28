# frozen_string_literal: true

# In-app inbox at /:username/home (the user home page).
class Users::InboxController < ApplicationController
  include UserHomeNamespace

  helper_method :inbox_list_params

  before_action { @sidebar_tab = 'notifications' }

  def index
    @inbox = inbox_service
    @deliveries = @inbox.list.page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
    @filter_counts = flyout_menus.inbox.filter_counts
    @repo_counts = flyout_menus.inbox.repo_counts
  end

  # Latest threads for the header bell dropdown (lazy turbo-frame)
  def recent
    @deliveries = EventBus::InboxService.new(current_user).list.limit(PAGE_SIZE_SM)
    render layout: false
  end

  # Opens a thread and marks it read. Inside the list page's detail dialog
  # (turbo-frame request) it renders the notification; otherwise it follows the subject link.
  # Hover prefetches (Turbo InstantClick) never mark anything read.
  def show
    @delivery = inbox_service.find(params[:id])
    unless @delivery.inbox_read? || prefetch_request?
      inbox_service.mark_read!(ids: @delivery.id)
      @delivery.inbox_read = true
      EventBus::InboxBroadcaster.changed(current_user)
    end
    return render layout: false if turbo_frame_request?

    redirect_to helpers.inbox_target_path(@delivery) || user_inbox_path(current_user.username)
  end

  # ids: mark those rows; otherwise every unread row under the current filters
  def mark_read
    inbox_service.mark_read!(ids: params[:ids].presence)
    EventBus::InboxBroadcaster.changed(current_user)
    redirect_to user_inbox_path(current_user.username, **inbox_list_params), status: :see_other
  end

  def mute
    inbox_service.mute!(params[:id], ActiveModel::Type::Boolean.new.cast(params[:muted]))
    EventBus::InboxBroadcaster.changed(current_user)
    redirect_to user_inbox_path(current_user.username, **inbox_list_params), status: :see_other
  end

  private

  def prefetch_request?
    request.headers['X-Sec-Purpose'] == 'prefetch' || request.headers['Sec-Purpose']&.include?('prefetch')
  end

  def inbox_service
    @inbox_service ||= EventBus::InboxService.new(
      current_user, filter: params[:filter], unread: params[:unread], repo: params[:repo]
    )
  end

  def inbox_list_params
    params.permit(:filter, :unread, :repo, :page).to_h.symbolize_keys.compact_blank
  end
end
