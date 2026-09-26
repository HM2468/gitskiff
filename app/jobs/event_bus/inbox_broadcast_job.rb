# frozen_string_literal: true

module EventBus
  class InboxBroadcastJob < ApplicationJob
    queue_as :notification
    sidekiq_options retry: 0

    def perform(user_id)
      user = User.find_by(id: user_id)
      InboxBroadcaster.broadcast(user) if user
    end
  end
end
