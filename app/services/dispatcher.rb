# frozen_string_literal: true

module Dispatcher
  # Raised by a channel when a delivery is intentionally not sent (inactive
  # hook, disabled route, blocked URL, muted thread ...). DeliveryJob marks the
  # delivery skipped instead of retrying.
  SkipDelivery = Class.new(StandardError)

  # Raised when a remote endpoint rejects or fails a request; retried by Sidekiq.
  HttpDeliveryError = Class.new(StandardError)

  def self.deliver(delivery)
    Router.deliver!(delivery)
  end
end
