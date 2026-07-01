# frozen_string_literal: true

module EventBus
  class Registry
    # -------------------------------------------------------------------------
    # Internal DSL helpers — build the EVENTS hash from structured definitions
    # -------------------------------------------------------------------------

    WEBHOOK_ONLY = {
      resolver:         'EventBus::Recipients::WebhookOnly',
      serializer:       'EventBus::Serializers::WebhookEvent',
      default_channels: %w[webhook],
      configurable:     true
    }.freeze

    # Expand a compact event list into the canonical hash format.
    # Entries may be:
    #   [ key, subject_class ]               — uses category-level defaults
    #   [ key, subject_class, overrides ]    — merges extra fields over defaults
    def self.build_events(category, defaults, *entries)
      entries.each_with_object({}) do |(key, subject_class, overrides), h|
        h[key] = defaults
          .merge(category:, subject_class:)
          .merge(overrides || {})
      end
    end
    private_class_method :build_events

    # -------------------------------------------------------------------------
    # Event definitions — grouped by category
    # -------------------------------------------------------------------------

    # ── Ticket ───────────────────────────────────────────────────────────────
    TICKET_EVENTS = build_events('ticket',
      { serializer: 'EventBus::Serializers::Ticket', configurable: true },

      # Multi-channel: database + email + webhook
      [ 'ticket.created',              'Ticket', resolver: 'EventBus::Recipients::TicketCreated',            default_channels: %w[database email webhook] ],
      [ 'ticket.assigned',             'Ticket', resolver: 'EventBus::Recipients::TicketAssigned',           default_channels: %w[database email webhook] ],
      [ 'ticket.state_changed',        'Ticket', resolver: 'EventBus::Recipients::TicketStatChanged',        default_channels: %w[database email webhook] ],
      [ 'ticket.collaborator_added',   'Ticket', resolver: 'EventBus::Recipients::TicketCollaboratorAdded',  default_channels: %w[database webhook] ],
      [ 'ticket.bulk_updated',         'Ticket', resolver: 'EventBus::Recipients::TicketBulkUpdated',        default_channels: %w[database] ],

      # Webhook-only fine-grained
      [ 'ticket.imported',             'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.deleted',              'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.commented',            'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.unassigned',           'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.collaborator_removed', 'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.type_changed',         'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.plan_time_changed',    'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.duration_changed',     'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.file_uploaded',        'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.file_deleted',         'Ticket', WEBHOOK_ONLY ],
      [ 'ticket.overdue',              'Ticket', WEBHOOK_ONLY ]
    ).freeze

    # ── Note ─────────────────────────────────────────────────────────────────
    NOTE_EVENTS = build_events('note',
      { serializer: 'EventBus::Serializers::Note', configurable: true },

      [ 'note.created', 'Note', resolver: 'EventBus::Recipients::NoteCreated', default_channels: %w[database email] ]
    ).freeze

    # ── Pull Request ─────────────────────────────────────────────────────────
    PULL_REQUEST_EVENTS = build_events('pull_request',
      { serializer: 'EventBus::Serializers::PullRequest', configurable: true },

      # Multi-channel lifecycle events
      [ 'pull_request.created',           'PullRequest', resolver: 'EventBus::Recipients::PullRequestCreated',          default_channels: %w[database email webhook] ],
      [ 'pull_request.reopened',          'PullRequest', resolver: 'EventBus::Recipients::PullRequestReopened',         default_channels: %w[database email webhook] ],
      [ 'pull_request.closed',            'PullRequest', resolver: 'EventBus::Recipients::PullRequestClosed',           default_channels: %w[database email webhook] ],
      [ 'pull_request.merged',            'PullRequest', resolver: 'EventBus::Recipients::PullRequestMerged',           default_channels: %w[database email webhook] ],
      [ 'pull_request.assigned',          'PullRequest', resolver: 'EventBus::Recipients::PullRequestAssigned',         default_channels: %w[database email] ],
      [ 'pull_request.review_requested',  'PullRequest', resolver: 'EventBus::Recipients::PullRequestReviewRequested',  default_channels: %w[database email] ],
      [ 'pull_request.recheck_requested', 'PullRequest', resolver: 'EventBus::Recipients::PullRequestRecheckRequested', default_channels: %w[database] ],

      # Webhook-only fine-grained
      [ 'pull_request.reviewer_assigned',   'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.reviewer_unassigned', 'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.review_passed',       'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.ticket_updated',      'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.push_code',           'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.commented',           'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.label_updated',       'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.draft_set',           'PullRequest', WEBHOOK_ONLY ],
      [ 'pull_request.draft_cancelled',     'PullRequest', WEBHOOK_ONLY ]
    ).freeze

    # ── Repo ─────────────────────────────────────────────────────────────────
    REPO_EVENTS = build_events('repo',
      { configurable: true },

      [ 'repo.push',            'Event',   resolver: 'EventBus::Recipients::RepoPush',           serializer: 'EventBus::Serializers::RepoPush',    default_channels: %w[webhook] ],
      [ 'repo.release_created', 'Release', resolver: 'EventBus::Recipients::RepoReleaseCreated', serializer: 'EventBus::Serializers::RepoRelease',  default_channels: %w[database webhook] ],

      # Webhook-only fine-grained
      [ 'repo.push_code',      'Event', WEBHOOK_ONLY ],
      [ 'repo.push_branch',    'Event', WEBHOOK_ONLY ],
      [ 'repo.delete_branch',  'Event', WEBHOOK_ONLY ],
      [ 'repo.push_tag',       'Event', WEBHOOK_ONLY ],
      [ 'repo.delete_tag',     'Event', WEBHOOK_ONLY ],
      [ 'repo.comment',        'Note',  WEBHOOK_ONLY ],
      [ 'repo.comment_commit', 'Note',  WEBHOOK_ONLY ]
    ).freeze

    # ── Sprint ────────────────────────────────────────────────────────────────
    SPRINT_EVENTS = build_events('sprint',
      WEBHOOK_ONLY,

      [ 'sprint.created',  'ScrumSprint' ],
      [ 'sprint.started',  'ScrumSprint' ],
      [ 'sprint.finished', 'ScrumSprint' ]
    ).freeze

    # ── Wiki ─────────────────────────────────────────────────────────────────
    WIKI_EVENTS = build_events('wiki',
      { configurable: true },

      [ 'wiki.document_mentioned', 'WikiNode', resolver: 'EventBus::Recipients::WikiDocumentMentioned', serializer: 'EventBus::Serializers::WikiDocument', default_channels: %w[database] ]
    ).freeze

    # ── Team ─────────────────────────────────────────────────────────────────
    TEAM_EVENTS = build_events('team',
      { serializer: 'EventBus::Serializers::TeamMember', default_channels: %w[database email], configurable: true },

      [ 'team.member_added',        'TeamMember', resolver: 'EventBus::Recipients::TeamMemberAdded' ],
      [ 'team.member_removed',      'TeamMember', resolver: 'EventBus::Recipients::TeamMemberRemoved' ],
      [ 'team.member_changed',      'TeamMember', resolver: 'EventBus::Recipients::TeamMemberChanged' ],
      [ 'team.member_role_changed', 'TeamMember', resolver: 'EventBus::Recipients::TeamMemberRoleChanged' ]
    ).freeze

    # ── CI ────────────────────────────────────────────────────────────────────
    CI_EVENTS = build_events('ci',
      { serializer: 'EventBus::Serializers::CiPipeline', default_channels: %w[database webhook], configurable: true },

      [ 'ci.pipeline_succeeded', 'CheckRun', resolver: 'EventBus::Recipients::CiPipelineSucceeded' ],
      [ 'ci.pipeline_failed',    'CheckRun', resolver: 'EventBus::Recipients::CiPipelineFailed' ]
    ).freeze

    # ── System ────────────────────────────────────────────────────────────────
    SYSTEM_EVENTS = build_events('system',
      { subject_class: nil, default_channels: %w[email], configurable: false },

      [ 'system.ssh_key_added',              'Key',  resolver: 'EventBus::Recipients::SystemSshKeyAdded',             serializer: 'EventBus::Serializers::SystemSshKey' ],
      [ 'system.notice',                      nil,   resolver: 'EventBus::Recipients::SystemNotice',                   serializer: 'EventBus::Serializers::SystemNotice',                default_channels: %w[database] ],
      [ 'system.namespace_path_changed',      nil,   resolver: 'EventBus::Recipients::SystemNamespacePathChanged',     serializer: 'EventBus::Serializers::SystemNamespacePathChanged' ],
      [ 'system.team_destroyed',              nil,   resolver: 'EventBus::Recipients::SystemTeamDestroyed',            serializer: 'EventBus::Serializers::SystemTeamDestroyed' ],
      [ 'system.team_created',                nil,   resolver: 'EventBus::Recipients::SystemTeamCreated',              serializer: 'EventBus::Serializers::SystemTeamCreated' ],
      [ 'system.email_binding',               nil,   resolver: 'EventBus::Recipients::SystemEmailBinding',             serializer: 'EventBus::Serializers::SystemEmailBinding' ],
      [ 'system.access_token_created',        nil,   resolver: 'EventBus::Recipients::SystemAccessTokenCreated',       serializer: 'EventBus::Serializers::SystemAccessToken' ],
      [ 'system.access_token_regenerated',    nil,   resolver: 'EventBus::Recipients::SystemAccessTokenRegenerated',   serializer: 'EventBus::Serializers::SystemAccessToken' ],
      [ 'system.access_token_scopes_changed', nil,   resolver: 'EventBus::Recipients::SystemAccessTokenScopesChanged', serializer: 'EventBus::Serializers::SystemAccessToken' ],
      [ 'system.user_password_reset',         nil,   resolver: 'EventBus::Recipients::SystemUserPasswordReset',        serializer: 'EventBus::Serializers::SystemUserPasswordReset' ],
      [ 'system.repo_moved',                  nil,   resolver: 'EventBus::Recipients::SystemRepoMoved',                serializer: 'EventBus::Serializers::SystemRepoMoved' ]
    ).freeze

    # -------------------------------------------------------------------------
    # Master registry — merge all categories
    # -------------------------------------------------------------------------

    EVENTS = [
      TICKET_EVENTS,
      NOTE_EVENTS,
      PULL_REQUEST_EVENTS,
      REPO_EVENTS,
      SPRINT_EVENTS,
      WIKI_EVENTS,
      TEAM_EVENTS,
      CI_EVENTS,
      SYSTEM_EVENTS
    ].reduce(:merge).freeze

    # -------------------------------------------------------------------------
    # Public API
    # -------------------------------------------------------------------------

    UnknownEventError = Class.new(StandardError)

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
      EVENTS.select { |_, v| v[:category] == category }.keys
    end

    def self.default_channels_for(event_key)
      fetch!(event_key)[:default_channels]
    end
  end
end
