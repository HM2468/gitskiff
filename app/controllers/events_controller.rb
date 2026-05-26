# frozen_string_literal: true

class EventsController < ApplicationController
  before_action :authenticate_user!

  # GET /dashboard/events
  def index
    limit   = per_page_param(default: PAGE_SIZE_MD, max: 50)
    prev_id = params[:prev_id].to_i

    events = Event.with_event(current_user.id, prev_id > 0 ? prev_id : nil, limit)
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )

    serialized = EventSerializer.new(events, params: { current_user: })
                                .as_json.map(&:deep_symbolize_keys)

    respond_to do |fmt|
      fmt.html do
        @events   = serialized
        @has_more = events.size == limit
        @prev_id  = events.last&.id
      end
      fmt.json do
        render json: {
          items:    serialized,
          has_more: events.size == limit,
          prev_id:  events.last&.id
        }
      end
    end
  end
end
