# frozen_string_literal: true

# Factory module for creating Event records from various application actions.
# Provides named constructors for each domain event type.
# Uses async workers when the event volume warrants it.
#
# Usage:
#   Events::Factory.push(repo, actor_id, data)
#   Events::Factory.star_repo(repo, actor_id)
module Events
  module Factory
    extend self

    def push(repo, actor_id, data, options = {})
      build_event(repo, actor_id, Event::PUSHED, attributes: { data: }, options:)
    end

    def leave_repo(repo, actor_id)
      build_event(repo, actor_id, Event::LEFT, attributes: { title: repo.namespace.human_name })
    end

    def kick_out_repo(repo, actor_id, user_id)
      build_event(repo, actor_id, Event::KICK_OUT,  attributes: { target_id: user_id, target_type: 'User', title: repo.namespace.human_name })
      build_event(repo, user_id,  Event::BE_LEFT,   attributes: { target_id: actor_id, target_type: 'User', title: repo.namespace.human_name })
    end

    def join_repo(repo, actor_id)
      build_event(repo, actor_id, Event::JOINED, attributes: { title: repo.namespace.human_name })
    end

    def star_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::STARRED, attributes: { public: false })
    end

    def fork_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::BE_FORKED, attributes: { repo_id: repo.parent_id, public: false })
    end

    def transfer_repo(old_path, repo, actor_id)
      return if actor_id.blank?

      build_record_event(repo, actor_id, Event::TRANSFER,
        attributes: { data: { before_repo_path: old_path, after_repo_path: repo.to_param }, public: false })
    end

    def destroy_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::DESTROYED,
        attributes: { repo_id: 0, title: repo.name_with_namespace })
    end

    def clear_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::CLEARED)
    end

    def sync_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::SYNCED)
    end

    def create_repo(repo, actor_id)
      build_record_event(repo, actor_id, Event::CREATED)
    end

    def destroy_ticket(ticket)
      return if ticket.team_id == 0

      build_activity_event(ticket, Event::DESTROYED,
        ticket.updated_by_id, "##{ticket.ident} #{ticket.title}")
    end

    def create_activity(record, status, uid = nil, title = nil)
      build_activity_event(record, status, uid, title)
    end

    private

    def build_record_event(record, actor_id, action, attributes: {})
      repo = record.is_a?(Repo) ? record : record.repo
      attributes = attributes.reverse_merge(target_id: record.id, target_type: record.class.name)
      build_event(repo, actor_id, action, attributes:)
    end

    def build_event(repo, actor_id, action, attributes: {}, options: {})
      attributes = attributes.reverse_merge(
        action:,
        author_id:  actor_id,
        repo_id:    repo.id,
        public:     repo.visibility_public?,
        team_id:    repo.team_id
      )
      target_id  = options.delete(:target_id)
      event      = Event.new(attributes)
      if target_id
        event.target_id   = target_id
        event.target_type = 'PullRequest'
      end
      async_save = options.delete(:async_save)
      event.options = options
      async_save ? Event::RecordJob.perform_later(event.attributes, event.data, event.options) : event.tap(&:save!)
      event
    rescue => ex
      Gitskiff::AppLogger.error("#{name}::#{__method__} raised #{ex}")
    end

    def build_activity_event(record, status, uid = nil, title = nil)
      uid ||= record.try(:updated_by_id) || record.try(:author_id)
      return if uid.nil?
      return if record.is_a?(Ticket) && record.skip_notify
      return if record.is_a?(Ticket) && record.source == 'shumei'
      return if record.is_a?(Note) && record.ticket.is_a?(Ticket) && record.ticket.source == 'shumei'

      event = Event.new(
        repo_id:   record.repo_id || 0,
        target:    record,
        action:    status,
        author_id: uid,
        public:    record.repo.try(:public),
        team_id:   (record.team_id if record.is_a?(Ticket)),
        title:
      )
      begin
        event.save!
        through = record.try(:updated_through_object)
        EventThroughRef.create!(event:, through:) if through
      rescue ActiveRecord::RecordInvalid => ex
        # use sentry here
      end
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
EventCreateService = Events::Factory
