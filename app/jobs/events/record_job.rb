# frozen_string_literal: true

class Events::RecordJob < ApplicationJob
  queue_as :event
  sidekiq_options retry: 0

  def perform(attributes, data, options)
    event = Event.new(attributes)
    event.options = options
    event.data = data.transform_keys(&:to_sym)
    event.save!
  rescue => ex
    # use sentry here
  end
end
