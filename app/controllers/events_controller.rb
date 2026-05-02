# frozen_string_literal: true

class EventsController < ApplicationController
  before_action :authenticate_user!

  # GET /dashboard/events (also mounted as /dashboard?scope=events via dashboard action)
  def index
    events = Event.with_event(current_user.id, nil, 30)
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )
    @events = EventSerializer.new(events, params: { current_user: })
                             .as_json.map(&:deep_symbolize_keys)
  end
end
