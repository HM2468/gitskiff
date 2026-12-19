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
      build_event(repo, actor_id, Event::LEFT, attributes: { title: repo.namespace.display_name })
    end

    def kick_out_repo(repo, actor_id, user_id)
      build_event(repo, actor_id, Event::KICK_OUT,  attributes: { target_id: user_id, target_type: 'User', title: repo.namespace.display_name })
      build_event(repo, user_id,  Event::BE_LEFT,   attributes: { target_id: actor_id, target_type: 'User', title: repo.namespace.display_name })
    end

    def join_repo(repo, actor_id)
      build_event(repo, actor_id, Event::JOINED, attributes: { title: repo.namespace.display_name })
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
      build_activity_event(ticket, Event::DESTROYED,
        ticket.updated_by_id, "#{ticket.ident} #{ticket.title}")
    end

    def create_activity(record, status, uid = nil, title = nil, **options)
      build_activity_event(record, status, uid, title, **options)
    end

    private

    def build_record_event(record, actor_id, action, attributes: {})
      repo = record.is_a?(Repo) ? record : record.repo
      attributes = attributes.reverse_merge(target_id: record.id, target_type: record.class.name)
      if action == Event::CREATED
        key = "#{record.class.name.underscore}:#{record.id}:created"
        return Event.find_by(source_key: key) if Event.exists?(source_key: key)
        attributes[:source_key] = key
      end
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
      attributes[:origin] ||= Activities::Context.origin || 'user'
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

    def build_activity_event(record, status, uid = nil, title = nil, origin: nil, silent: false, created_at: nil, data: nil)
      uid ||= status == Event::CREATED || record.is_a?(Comment) ? record.try(:author_id) : record.try(:updated_by_id)
      uid ||= record.try(:creator_id)
      return if uid.nil?

      source_key = "#{record.class.name.underscore}:#{record.id}:created" if [Event::CREATED, Event::COMMENTED].include?(status)
      if source_key
        existing = Event.find_by(target_type: record.class.name, target_id: record.id, action: status, author_id: uid)
        return existing if existing
      end
      repo = record.try(:repo)
      team_id = record.try(:team_id)
      team_id ||= record.target.try(:team_id) if record.is_a?(Comment)
      origin ||= Activities::Context.origin || (record.try(:skip_notify) ? 'seed' : 'user')

      event = Event.new(
        repo_id:   repo&.id || 0,
        target:    record,
        action:    status,
        author_id: uid,
        public:    repo&.visibility_public? || false,
        team_id:   team_id || 0,
        title:, origin:, source_key:,
        created_at: created_at || Time.current
      )
      event.data = data
      event.options = { silent: silent || !!record.try(:skip_notify) }
      Event.transaction(requires_new: true) { event.save! }
      event
    rescue ActiveRecord::RecordNotUnique
      Event.find_by!(source_key: source_key)
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
EventCreateService = Events::Factory
