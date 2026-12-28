# frozen_string_literal: true

# Pushes inbox changes to a user's open pages over Turbo Streams:
#   [user, :inbox]      - header bell badge + dropdown frame (every page)
#   [user, :inbox_page] - morph refresh of the inbox page itself
#
# Bursts (a push touching many tickets, mark-all-read) are coalesced into one
# broadcast per user: the first change schedules a job WAIT later and holds a
# lock that expires before the job runs, so later changes are either covered
# by that job or schedule the next one.
class EventBus::InboxBroadcaster
  WAIT = 2.seconds
  LOCK_TTL = 1.5.seconds

  def self.changed(user)
    return if user.nil?
    return unless Rails.cache.write("inbox_broadcast:#{user.id}", 1, unless_exist: true, expires_in: LOCK_TTL)

    EventBus::InboxBroadcastJob.set(wait: WAIT).perform_later(user.id)
  end

  def self.broadcast(user)
    count = EventBus::InboxService.unread_count(user)
    I18n.with_locale(Users::LocaleService.new(user.id).get.to_sym) do
      Turbo::StreamsChannel.broadcast_replace_to(
        [ user, :inbox ], target: 'inbox_badge', partial: 'users/inbox/badge', locals: { user:, count: }
      )
      Turbo::StreamsChannel.broadcast_replace_to(
        [ user, :inbox ], target: 'inbox_recent', partial: 'users/inbox/recent_frame', locals: { user: }
      )
    end
    Turbo::StreamsChannel.broadcast_refresh_to([ user, :inbox_page ])
  end
end
