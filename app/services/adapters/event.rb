# frozen_string_literal: true

# Adapter module for event queries.
# Provides a uniform interface; always delegates to SQL (ES path removed).
module Adapters
  module Event
    extend self

    def with_user(*args)     = ::Event.with_user(*args)
    def with_event(*args)    = ::Event.with_event(*args)
    def with_repos(*args)    = ::Event.with_repos(*args)
    def with_team(*args)     = ::Event.with_team(*args)
    def with_received_event(*args) = ::Event.received_events_with(*args)
    def with_report(*args)   = ::Event.with_report(*args)
  end
end

# Backward-compatibility alias — remove after all callers are updated.
EventAdaptService = Adapters::Event
