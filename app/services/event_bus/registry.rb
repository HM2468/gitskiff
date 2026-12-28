# frozen_string_literal: true

module EventBus
  class Registry
    UnknownEventError = Class.new(StandardError)

    # Channels delivered to individual users; the rest target hooks or team integrations.
    USER_CHANNELS = %w[database email].freeze

    # DSL

    @events = {}

    # Short aliases — strip the repeated namespace prefix inside the block
    R = 'EventBus::Recipients'
    S = 'EventBus::Serializers'

    # locked: user channels recipients cannot switch off (e.g. security mail)
    def self.define(category, subject_class:, serializer:, locked: [], &block)
      ctx = Context.new(category, subject_class, serializer, locked)
      ctx.instance_eval(&block)
      @events.merge!(ctx.events)
    end

    class Context
      attr_reader :events

      def initialize(category, subject_class, serializer, locked)
        @category      = category
        @subject_class = subject_class
        @serializer    = serializer
        @locked        = locked
        @events        = {}
      end

      # event 'ticket.created', channels: %w[database webhook], optional: %w[email], resolver: 'TicketCreated'
      #   channels: enabled by default
      #   optional: disabled by default, recipients may opt in
      #   preference_key: the event whose notification preferences apply (default: this one);
      #                   such an event has no row of its own in the settings
      #   integrations:   false keeps the event out of team IM routes (also '*' ones)
      #   security:       mailed to the recipient's security address, not the notification one
      def event(key, channels:, resolver:, optional: [], subject_class: nil, serializer: nil, user_subscribable: false,
                preference_key: nil, integrations: true, security: false)
        @events[key] = build(key, channels, optional, resolver, subject_class, serializer, user_subscribable,
                             preference_key:, integrations:, security:)
      end

      # webhook 'ticket.unassigned', 'ticket.deleted', ...
      def webhook(*keys, subject_class: nil, serializer: nil, user_subscribable: false)
        keys.each do |key|
          @events[key] = build(key, %w[webhook], [], 'WebhookOnly', subject_class, serializer, user_subscribable)
        end
      end

      private

      def build(key, channels, optional, resolver, subject_class, serializer, user_subscribable,
                preference_key: nil, integrations: true, security: false)
        available = (channels | optional).freeze
        locked    = (@locked & available).freeze
        preference_key ||= key
        {
          category:           @category,
          i18n_key:           "event_bus.events.#{key}",
          subject_class:      subject_class || @subject_class,
          resolver:           "#{R}::#{resolver}",
          serializer:         "#{S}::#{serializer || @serializer}",
          default_channels:   channels.freeze,
          available_channels: available,
          locked_channels:    locked,
          user_configurable:  preference_key == key && ((available & USER_CHANNELS) - locked).any?,
          user_subscribable:,
          preference_key:,
          integrations:,
          security:
        }.freeze
      end
    end

    # Event definitions

    # Ticket and comment events are not user_subscribable: repo webhooks don't
    # offer them, team webhooks (see .subscribable_keys) and IM routes do.
    define 'ticket', subject_class: 'Ticket', serializer: 'TicketSerializer' do
      event 'ticket.created',            channels: %w[database email webhook], resolver: 'TicketCreated'
      event 'ticket.assigned',           channels: %w[database email webhook], resolver: 'TicketAssigned'
      event 'ticket.state_changed',      channels: %w[database email webhook], resolver: 'TicketStateChanged'
      event 'ticket.collaborator_added', channels: %w[database webhook], optional: %w[email], resolver: 'TicketCollaboratorAdded'

      webhook 'ticket.unassigned', 'ticket.collaborator_removed', 'ticket.type_changed', 'ticket.deleted'
      webhook 'ticket.file_uploaded', 'ticket.file_deleted'
    end

    define 'comment', subject_class: 'Comment', serializer: 'CommentSerializer' do
      # KB discussions stay inside the app: no repo webhooks, email or IM.
      event 'kb.comment_created', channels: %w[database], resolver: 'CommentCreated',
                                 preference_key: 'comment.created', integrations: false
      event 'kb.comment_mentions_added', channels: %w[database], resolver: 'CommentMentionsAdded',
                                        preference_key: 'comment.created', integrations: false
      event 'comment.created', channels: %w[database email webhook], resolver: 'CommentCreated'
      # Users @mentioned by an edit of a comment, who were not notified before:
      # governed by the comment preferences, no webhook or IM of its own
      event 'comment.mentions_added', channels: %w[database email], resolver: 'CommentMentionsAdded',
                                      preference_key: 'comment.created', integrations: false
    end

    define 'pull_request', subject_class: 'PullRequest', serializer: 'PullRequestSerializer' do
      event 'pull_request.created',           channels: %w[database email webhook], resolver: 'PullRequestCreated',          user_subscribable: true
      event 'pull_request.reopened',          channels: %w[database email webhook], resolver: 'PullRequestReopened',         user_subscribable: true
      event 'pull_request.closed',            channels: %w[database email webhook], resolver: 'PullRequestClosed',           user_subscribable: true
      event 'pull_request.merged',            channels: %w[database email webhook], resolver: 'PullRequestMerged',           user_subscribable: true
      event 'pull_request.review_requested',  channels: %w[database email],         resolver: 'PullRequestReviewRequested'
      event 'pull_request.recheck_requested', channels: %w[database], optional: %w[email], resolver: 'PullRequestRecheckRequested'

      webhook 'pull_request.review_passed',       user_subscribable: true
      webhook 'pull_request.push_code',           user_subscribable: true
      webhook 'pull_request.reviewer_assigned'
      webhook 'pull_request.reviewer_unassigned'
      webhook 'pull_request.ticket_updated'
      webhook 'pull_request.label_updated'
      webhook 'pull_request.draft_set'
      webhook 'pull_request.draft_cancelled'
    end

    define 'repo', subject_class: 'Event', serializer: 'RepoPushSerializer' do
      event 'repo.release_created', channels: %w[database webhook], resolver: 'RepoReleaseCreated',  user_subscribable: true,
            subject_class: 'Release', serializer: 'RepoReleaseSerializer'

      webhook 'repo.push_code',      user_subscribable: true
      webhook 'repo.push_tag',       user_subscribable: true
      webhook 'repo.comment',        user_subscribable: true, subject_class: 'Comment', serializer: 'CommentSerializer'
    end

    define 'sprint', subject_class: 'Sprint', serializer: 'SprintSerializer' do
      webhook 'sprint.created', 'sprint.started', 'sprint.finished'
    end

    define 'team', subject_class: 'TeamMember', serializer: 'TeamMemberSerializer' do
      event 'team.member_added',        channels: %w[database email], resolver: 'TeamMemberAdded'
      event 'team.member_removed',      channels: %w[database email], resolver: 'TeamMemberRemoved'
      event 'team.member_changed',      channels: %w[database email], resolver: 'TeamMemberChanged'
      event 'team.member_role_changed', channels: %w[database email], resolver: 'TeamMemberRoleChanged'
    end

    # Account and security notices: the email cannot be switched off.
    define 'system', subject_class: nil, serializer: 'SystemSerializer', locked: %w[email] do
      event 'system.ssh_key_added',               channels: %w[email],    resolver: 'SystemSshKeyAdded', security: true
      event 'system.namespace_path_changed',      channels: %w[email],    resolver: 'SystemNamespacePathChanged'
      event 'system.team_destroyed',              channels: %w[email],    resolver: 'SystemTeamDestroyed'
      event 'system.team_created',                channels: %w[email],    resolver: 'SystemTeamCreated'
      event 'system.email_binding',               channels: %w[email],    resolver: 'SystemEmailBinding'
      event 'system.access_token_created',        channels: %w[email],    resolver: 'SystemAccessTokenCreated', security: true
      event 'system.oauth_app_authorized',        channels: %w[email],    resolver: 'SystemOauthAppAuthorized', security: true
      event 'system.user_password_reset',         channels: %w[email],    resolver: 'SystemUserPasswordReset', security: true
      event 'system.repo_moved',                  channels: %w[email],    resolver: 'SystemRepoMoved'
      event 'system.repo_backup_verify_failed',   channels: %w[email],    resolver: 'SystemRepoBackupVerifyFailed'
    end

    EVENTS = @events.freeze

    # Public API

    def self.fetch!(event_key)
      EVENTS.fetch(event_key) { raise UnknownEventError, "Unknown event: #{event_key}" }
    end

    def self.fetch(event_key)
      EVENTS[event_key]
    end

    def self.all_keys
      EVENTS.keys
    end

    def self.categories
      EVENTS.values.map { |v| v[:category] }.uniq
    end

    def self.keys_for_category(category)
      EVENTS.filter_map { |k, v| k if v[:category] == category }
    end

    # The event whose notification preferences govern event_key
    def self.preference_key(event_key)
      fetch!(event_key)[:preference_key]
    end

    def self.default_channels_for(event_key)
      fetch!(event_key)[:default_channels]
    end

    # Human-readable event name in the current locale
    def self.label(event_key)
      I18n.t(fetch!(event_key)[:i18n_key])
    end

    def self.category_label(category)
      I18n.t("event_bus.categories.#{category}")
    end

    def self.locked?(event_key, channel)
      fetch!(event_key)[:locked_channels].include?(channel)
    end

    # User channels a recipient can see in notification settings for this event
    def self.user_channels_for(event_key)
      fetch!(event_key)[:available_channels] & USER_CHANNELS
    end

    # Event keys that appear in the personal notification settings
    def self.user_configurable_keys
      EVENTS.filter_map { |k, v| k if v[:user_configurable] }
    end

    # Returns event keys that custom hooks are allowed to subscribe to
    def self.user_subscribable_keys
      EVENTS.filter_map { |k, v| k if v[:user_subscribable] }
    end

    # Returns all event keys that include the webhook channel
    def self.all_webhook_keys
      EVENTS.filter_map { |k, v| k if v[:default_channels].include?('webhook') }
    end

    # Categories owned by repo webhooks; team webhooks don't offer them
    REPO_HOOK_CATEGORIES = %w[pull_request repo].freeze

    # Event keys a custom hook may subscribe to, by WebHook#level: repo hooks get
    # the user_subscribable events, team hooks (repo_id nil) the webhook events
    # outside REPO_HOOK_CATEGORIES (tickets, comments, sprints)
    def self.subscribable_keys(level)
      return user_subscribable_keys unless level.to_sym == :team

      all_webhook_keys.reject { |k| REPO_HOOK_CATEGORIES.include?(fetch!(k)[:category]) }
    end

    # Returns webhook event keys grouped by category, filtered by hook kind and level
    def self.grouped_for_ui(kind: :system, level: :repo)
      keys = kind == :custom ? subscribable_keys(level) : all_webhook_keys
      keys.group_by { |k| fetch!(k)[:category] }
    end
  end
end
