# frozen_string_literal: true

module EventBus
  class Publisher
    def self.call(event_key:, actor:, subject:, team: nil, sprint: nil, metadata: {})
      new(
        event_key:,
        actor:,
        subject:,
        team:,
        sprint:,
        metadata:
      ).call
    end

    def initialize(event_key:, actor:, subject:, team: nil, sprint: nil, metadata: {})
      @event_key = event_key
      @actor     = actor
      @subject   = subject
      # Callers commonly pass repo&.team, which returns NullTeam::INSTANCE (not
      # nil) for unowned repos — normalize it here so NotifyEvent's belongs_to
      # doesn't raise AssociationTypeMismatch.
      @team      = team.is_a?(Team) ? team : nil
      @sprint    = sprint
      @metadata  = metadata
    end

    def call
      Registry.fetch!(@event_key)

      event = NotifyEvent.create!(
        event_key:   @event_key,
        actor:       @actor,
        subject:     @subject,
        team:        @team,
        sprint_id:   @sprint&.id,
        metadata:    @metadata,
        occurred_at: Time.current,
        status:      :pending
      )

      EventBus::FanoutJob.perform_later(event.id)

      event
    rescue Registry::UnknownEventError => e
      Gitskiff::AppLogger.error "EventBus::Publisher unknown event: #{e.message}"
      raise
    rescue => e
      Gitskiff::AppLogger.error "EventBus::Publisher failed for #{@event_key}: #{e.message}"
      raise
    end
  end
end
