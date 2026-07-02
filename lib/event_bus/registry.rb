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
      def event(key, channels:, resolver:, subject_class: nil, serializer: nil)
        @events[key] = {
          category:         @category,
          subject_class:    subject_class || @subject_class,
          resolver:         "#{R}::#{resolver}",
          serializer:       "#{S}::#{serializer || @serializer}",
          default_channels: channels,
          configurable:     @configurable
        }
      end

      # webhook 'ticket.imported', 'ticket.deleted', ...
      def webhook(*keys, subject_class: nil)
        keys.each do |key|
          @events[key] = {
            category:         @category,
            subject_class:    subject_class || @subject_class,
            resolver:         "#{R}::WebhookOnly",
            serializer:       "#{S}::WebhookEvent",
            default_channels: %w[webhook],
            configurable:     true
          }
        end
      end
    end

    # ── Event definitions ─────────────────────────────────────────────────────

    define 'ticket', subject_class: 'Ticket', serializer: 'Ticket' do
      event 'ticket.created',            channels: %w[database email webhook], resolver: 'TicketCreated'
      event 'ticket.assigned',           channels: %w[database email webhook], resolver: 'TicketAssigned'
      event 'ticket.state_changed',      channels: %w[database email webhook], resolver: 'TicketStateChanged'
      event 'ticket.collaborator_added', channels: %w[database webhook],       resolver: 'TicketCollaboratorAdded'
      event 'ticket.bulk_updated',       channels: %w[database],               resolver: 'TicketBulkUpdated'

      webhook 'ticket.imported', 'ticket.deleted', 'ticket.commented',
              'ticket.unassigned', 'ticket.collaborator_removed',
              'ticket.type_changed', 'ticket.plan_time_changed',
              'ticket.duration_changed', 'ticket.file_uploaded',
              'ticket.file_deleted', 'ticket.overdue'
    end

    define 'note', subject_class: 'Note', serializer: 'Note' do
      event 'note.created', channels: %w[database email webhook], resolver: 'NoteCreated'
    end

    define 'pull_request', subject_class: 'PullRequest', serializer: 'PullRequest' do
      event 'pull_request.created',           channels: %w[database email webhook], resolver: 'PullRequestCreated'
      event 'pull_request.reopened',          channels: %w[database email webhook], resolver: 'PullRequestReopened'
      event 'pull_request.closed',            channels: %w[database email webhook], resolver: 'PullRequestClosed'
      event 'pull_request.merged',            channels: %w[database email webhook], resolver: 'PullRequestMerged'
      event 'pull_request.assigned',          channels: %w[database email],         resolver: 'PullRequestAssigned'
      event 'pull_request.review_requested',  channels: %w[database email],         resolver: 'PullRequestReviewRequested'
      event 'pull_request.recheck_requested', channels: %w[database],               resolver: 'PullRequestRecheckRequested'

      webhook 'pull_request.reviewer_assigned', 'pull_request.reviewer_unassigned',
              'pull_request.review_passed',      'pull_request.ticket_updated',
              'pull_request.push_code',          'pull_request.commented',
              'pull_request.label_updated',      'pull_request.draft_set',
              'pull_request.draft_cancelled'
    end

    define 'repo', subject_class: 'Event', serializer: 'RepoPush' do
      event 'repo.push',            channels: %w[webhook],          resolver: 'RepoPush'
      event 'repo.release_created', channels: %w[database webhook], resolver: 'RepoReleaseCreated',
            subject_class: 'Release', serializer: 'RepoRelease'

      webhook 'repo.push_code', 'repo.push_branch', 'repo.delete_branch',
              'repo.push_tag',  'repo.delete_tag'
      webhook 'repo.comment', 'repo.comment_commit', subject_class: 'Note'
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
  end
end
