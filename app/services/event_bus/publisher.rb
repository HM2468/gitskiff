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
        repo_id:     resolve_repo_id,
        sprint_id:   @sprint&.id,
        metadata:    @metadata,
        occurred_at: Time.current,
        status:      :pending
      )
      capture_snapshot(event) if @subject.try(:destroyed?)

      receipt = @subject.try(:options)&.[](:push_receipt)
      receipt ||= @subject if @subject.is_a?(GitPushReceipt)
      receipt ||= GitPushReceipt.find(@metadata[:push_receipt_id]) if @metadata[:push_receipt_id]
      if receipt
        receipt.defer_job(EventBus::FanoutJob, event.id)
        EventBus::Listeners.jobs_for(event.event_key, skip_ci: event.metadata['skip_ci'])
                           .each { |job| receipt.defer_job(job, event.id) }
      else
        EventBus::FanoutJob.perform_later(event.id)
        EventBus::Listeners.enqueue(event)
      end

      event
    rescue Registry::UnknownEventError => e
      Gitskiff::AppLogger.error "EventBus::Publisher unknown event: #{e.message}"
      raise
    rescue => e
      Gitskiff::AppLogger.error "EventBus::Publisher failed for #{@event_key}: #{e.message}"
      raise
    end

    private

    def resolve_repo_id
      return @subject.id if @subject.is_a?(Repo)
      return @subject.subject.id if @subject.is_a?(GitPushReceipt)

      # Legacy tables default repo_id to 0
      id = @subject.try(:repo_id)
      id.to_i.positive? ? id : nil
    end

    # Fanout runs after the row is gone, so serialize while the in-memory
    # record (and its loaded associations) is still available.
    def capture_snapshot(event)
      serializer = Registry.fetch!(@event_key)[:serializer].constantize
      event.update_column(:snapshot, serializer.new(event).call)
    end
  end
end
