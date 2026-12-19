# frozen_string_literal: true

module Activities
  class FeedPresenter
    # The events/list partial reads serialized hashes, dated in the viewer's zone
    def self.call(events, current_user:, zone:)
      events = Event.preload_data(events, [ :target, :team, :event_data_obj, :author, repo: :namespace ])
      legacy_renames = legacy_document_renames(events)
      EventSerializer.new(events, params: { current_user: }).as_json.map(&:deep_symbolize_keys).each do |event|
        event[:event_action][:rename] ||= legacy_renames[event[:id]] if legacy_renames.key?(event[:id])
        event[:created_at] = event[:created_at].to_time.in_time_zone(zone).iso8601
      end
    end

    # Older events have no snapshot. Only use a log when it can be matched
    # unambiguously to the same document and author immediately before the event.
    private_class_method def self.legacy_document_renames(events)
      updates = events.select { |event| event.target_type == 'WikiEntry' && event.action == Event::UPDATED }
      return {} if updates.empty?

      first, last = updates.map(&:created_at).minmax
      logs = OperateLog.where(target_type: 'WikiEntry', target_id: updates.map(&:target_id),
                              user_id: updates.map(&:author_id), created_at: (first - 1.second)..last)
                       .group_by { |log| [log.target_id, log.user_id] }
      updates.each_with_object({}) do |event, renames|
        next if event.data.present?

        candidates = logs.fetch([event.target_id, event.author_id], []).select do |log|
          (event.created_at - 1.second..event.created_at).cover?(log.created_at)
        end
        next unless candidates.one?

        log = candidates.first
        next unless log.state_type == OperateLogs::ActionCode::KB_DOC_RENAME
        next unless updates.one? do |update|
          update.target_id == log.target_id && update.author_id == log.user_id &&
            (log.created_at..log.created_at + 1.second).cover?(update.created_at)
        end

        renames[event.id] = { before: log.before_change_value, after: log.after_change_value }
      end
    end
  end
end
