# frozen_string_literal: true

module EventBus
  class Registry
    UnknownEventError = Class.new(StandardError)

    # ── DSL ──────────────────────────────────────────────────────────────────

    @events = {}

    # Short aliases — strip the repeated namespace prefix inside the block
    R = 'EventBus::Recipients'
    S = 'EventBus::Serializers'

    def self.define(category, subject_class:, serializer:, configurable: true, &block)
      ctx = Context.new(category, subject_class, serializer, configurable)
      ctx.instance_eval(&block)
      @events.merge!(ctx.events)
    end

    class Context
      attr_reader :events

      def initialize(category, subject_class, serializer, configurable)
        @category      = category
        @subject_class = subject_class
        @serializer    = serializer
        @configurable  = configurable
        @events        = {}
      end

      # event 'ticket.created', channels: %w[database email webhook], resolver: TicketCreated
      def event(key, channels:, resolver:, subject_class: nil, serializer: nil, user_subscribable: false)
        @events[key] = {
          category:          @category,
          subject_class:     subject_class || @subject_class,
          resolver:          "#{R}::#{resolver}",
          serializer:        "#{S}::#{serializer || @serializer}",
          default_channels:  channels,
          configurable:      @configurable,
          user_subscribable: user_subscribable
        }
      end

      # webhook 'ticket.imported', 'ticket.deleted', ...
      def webhook(*keys, subject_class: nil, user_subscribable: false)
        keys.each do |key|
          @events[key] = {
            category:          @category,
            subject_class:     subject_class || @subject_class,
            resolver:          "#{R}::WebhookOnly",
            serializer:        "#{S}::WebhookEvent",
            default_channels:  %w[webhook],
            configurable:      true,
            user_subscribable: user_subscribable
          }
        end
      end
    end

    # ── Event definitions ─────────────────────────────────────────────────────

    define 'ticket', subject_class: 'Ticket', serializer: 'Ticket' do
      event 'ticket.created',            channels: %w[database email webhook], resolver: 'TicketCreated',            user_subscribable: true
      event 'ticket.assigned',           channels: %w[database email webhook], resolver: 'TicketAssigned',           user_subscribable: true
      event 'ticket.state_changed',      channels: %w[database email webhook], resolver: 'TicketStateChanged',       user_subscribable: true
      event 'ticket.collaborator_added', channels: %w[database webhook],       resolver: 'TicketCollaboratorAdded',  user_subscribable: true
      event 'ticket.bulk_updated',       channels: %w[database],               resolver: 'TicketBulkUpdated'

      webhook 'ticket.commented',             user_subscribable: true
      webhook 'ticket.unassigned',            user_subscribable: true
      webhook 'ticket.collaborator_removed',  user_subscribable: true
      webhook 'ticket.type_changed',          user_subscribable: true
      webhook 'ticket.deleted',               user_subscribable: true
      webhook 'ticket.overdue',               user_subscribable: true
      webhook 'ticket.imported'
      webhook 'ticket.plan_time_changed'
      webhook 'ticket.duration_changed'
      webhook 'ticket.file_uploaded'
      webhook 'ticket.file_deleted'
    end

    define 'note', subject_class: 'Note', serializer: 'Note' do
      event 'note.created', channels: %w[database email webhook], resolver: 'NoteCreated', user_subscribable: true
    end

    define 'pull_request', subject_class: 'PullRequest', serializer: 'PullRequest' do
      event 'pull_request.created',           channels: %w[database email webhook], resolver: 'PullRequestCreated',          user_subscribable: true
      event 'pull_request.reopened',          channels: %w[database email webhook], resolver: 'PullRequestReopened',         user_subscribable: true
      event 'pull_request.closed',            channels: %w[database email webhook], resolver: 'PullRequestClosed',           user_subscribable: true
      event 'pull_request.merged',            channels: %w[database email webhook], resolver: 'PullRequestMerged',           user_subscribable: true
      event 'pull_request.assigned',          channels: %w[database email],         resolver: 'PullRequestAssigned'
      event 'pull_request.review_requested',  channels: %w[database email],         resolver: 'PullRequestReviewRequested'
      event 'pull_request.recheck_requested', channels: %w[database],               resolver: 'PullRequestRecheckRequested'

      webhook 'pull_request.commented',           user_subscribable: true
      webhook 'pull_request.review_passed',       user_subscribable: true
      webhook 'pull_request.push_code',           user_subscribable: true
      webhook 'pull_request.reviewer_assigned'
      webhook 'pull_request.reviewer_unassigned'
      webhook 'pull_request.ticket_updated'
      webhook 'pull_request.label_updated'
      webhook 'pull_request.draft_set'
      webhook 'pull_request.draft_cancelled'
    end

    define 'repo', subject_class: 'Event', serializer: 'RepoPush' do
      event 'repo.push',            channels: %w[webhook],          resolver: 'RepoPush',            user_subscribable: true
      event 'repo.release_created', channels: %w[database webhook], resolver: 'RepoReleaseCreated',  user_subscribable: true,
            subject_class: 'Release', serializer: 'RepoRelease'

      webhook 'repo.push_code',      user_subscribable: true
      webhook 'repo.push_branch',    user_subscribable: true
      webhook 'repo.delete_branch',  user_subscribable: true
      webhook 'repo.push_tag',       user_subscribable: true
      webhook 'repo.delete_tag',     user_subscribable: true
      webhook 'repo.comment',        user_subscribable: true, subject_class: 'Note'
      webhook 'repo.comment_commit', user_subscribable: true, subject_class: 'Note'
    end

    define 'sprint', subject_class: 'ScrumSprint', serializer: 'WebhookEvent' do
      webhook 'sprint.created', 'sprint.started', 'sprint.finished'
    end

    define 'wiki', subject_class: 'WikiNode', serializer: 'WikiDocument' do
      event 'wiki.document_mentioned', channels: %w[database], resolver: 'WikiDocumentMentioned'
    end

    define 'team', subject_class: 'TeamMember', serializer: 'TeamMember' do
      event 'team.member_added',        channels: %w[database email], resolver: 'TeamMemberAdded'
      event 'team.member_removed',      channels: %w[database email], resolver: 'TeamMemberRemoved'
      event 'team.member_changed',      channels: %w[database email], resolver: 'TeamMemberChanged'
      event 'team.member_role_changed', channels: %w[database email], resolver: 'TeamMemberRoleChanged'
    end

    define 'ci', subject_class: 'CheckRun', serializer: 'CiPipeline' do
      event 'ci.pipeline_succeeded', channels: %w[database webhook], resolver: 'CiPipelineSucceeded'
      event 'ci.pipeline_failed',    channels: %w[database webhook], resolver: 'CiPipelineFailed'
    end

    define 'system', subject_class: nil, serializer: nil, configurable: false do
      event 'system.ssh_key_added',              channels: %w[email],    resolver: 'SystemSshKeyAdded',             serializer: 'SystemSshKey'
      event 'system.notice',                     channels: %w[database], resolver: 'SystemNotice',                   serializer: 'SystemNotice'
      event 'system.namespace_path_changed',     channels: %w[email],    resolver: 'SystemNamespacePathChanged',     serializer: 'SystemNamespacePathChanged'
      event 'system.team_destroyed',             channels: %w[email],    resolver: 'SystemTeamDestroyed',            serializer: 'SystemTeamDestroyed'
      event 'system.team_created',               channels: %w[email],    resolver: 'SystemTeamCreated',              serializer: 'SystemTeamCreated'
      event 'system.email_binding',              channels: %w[email],    resolver: 'SystemEmailBinding',             serializer: 'SystemEmailBinding'
      event 'system.access_token_created',       channels: %w[email],    resolver: 'SystemAccessTokenCreated',       serializer: 'SystemAccessToken'
      event 'system.access_token_regenerated',   channels: %w[email],    resolver: 'SystemAccessTokenRegenerated',   serializer: 'SystemAccessToken'
      event 'system.access_token_scopes_changed', channels: %w[email],   resolver: 'SystemAccessTokenScopesChanged', serializer: 'SystemAccessToken'
      event 'system.user_password_reset',        channels: %w[email],    resolver: 'SystemUserPasswordReset',        serializer: 'SystemUserPasswordReset'
      event 'system.repo_moved',                 channels: %w[email],    resolver: 'SystemRepoMoved',                serializer: 'SystemRepoMoved'
    end

    EVENTS = @events.freeze

    # ── Public API ────────────────────────────────────────────────────────────

    def self.fetch!(event_key)
      EVENTS.fetch(event_key) { raise UnknownEventError, "Unknown event: #{event_key}" }
    end

    def self.fetch(event_key)
      EVENTS[event_key]
    end

    def self.all_keys
      EVENTS.keys
    end

    def self.keys_for_category(category)
      EVENTS.filter_map { |k, v| k if v[:category] == category }
    end

    def self.default_channels_for(event_key)
      fetch!(event_key)[:default_channels]
    end

    # Returns event keys that custom hooks are allowed to subscribe to
    def self.user_subscribable_keys
      EVENTS.filter_map { |k, v| k if v[:user_subscribable] }
    end

    # Returns all event keys that include the webhook channel
    def self.all_webhook_keys
      EVENTS.filter_map { |k, v| k if v[:default_channels]&.include?('webhook') }
    end

    # Returns webhook event keys grouped by category, filtered by hook kind
    def self.grouped_for_ui(kind: :system)
      keys = kind == :custom ? user_subscribable_keys : all_webhook_keys
      keys.group_by { |k| k.split('.').first }
    end
  end
end
