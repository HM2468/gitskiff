# frozen_string_literal: true

# In-app inbox at /:username/home (the user home page).
class InboxController < ApplicationController
  include UserHomeNamespace

  helper_method :inbox_list_params

  before_action { @sidebar_tab = 'notifications' }

  def index
    @inbox = inbox_service
    @deliveries = @inbox.list.page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
    @filter_counts = @inbox.filter_counts
    @repo_counts = @inbox.repo_counts
  end

  # Latest threads for the header bell dropdown (lazy turbo-frame)
  def recent
    @deliveries = EventBus::InboxService.new(current_user).list.limit(PAGE_SIZE_SM)
    render layout: false
  end

  # Opens a thread: marks it read and follows the subject link
  def show
    delivery = inbox_service.find(params[:id])
    inbox_service.mark_read!(ids: delivery.id)
    EventBus::InboxBroadcaster.changed(current_user)
    redirect_to inbox_target_path(delivery)
  end

  # ids: mark those rows; otherwise every unread row under the current filters
  def mark_read
    inbox_service.mark_read!(ids: params[:ids].presence)
    EventBus::InboxBroadcaster.changed(current_user)
    redirect_to user_home_path(current_user.username, **inbox_list_params), status: :see_other
  end

  def mute
    inbox_service.mute!(params[:id], ActiveModel::Type::Boolean.new.cast(params[:muted]))
    EventBus::InboxBroadcaster.changed(current_user)
    redirect_to user_home_path(current_user.username, **inbox_list_params), status: :see_other
  end

  private

  def inbox_service
    @inbox_service ||= EventBus::InboxService.new(
      current_user, filter: params[:filter], unread: params[:unread], repo: params[:repo]
    )
  end

  def inbox_list_params
    params.permit(:filter, :unread, :repo, :page).to_h.symbolize_keys.compact_blank
  end

  # Only the path of the stored subject URL is followed, never its host.
  def inbox_target_path(delivery)
    url = helpers.inbox_presentation(delivery)['url'].presence
    uri = url && URI.parse(url)
    return user_home_path(current_user.username) unless uri&.path&.match?(%r{\A/(?!/)})

    [ uri.path, (uri.query && "?#{uri.query}"), (uri.fragment && "##{uri.fragment}") ].join
  rescue URI::InvalidURIError
    user_home_path(current_user.username)
  end
end
