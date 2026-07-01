# frozen_string_literal: true

module EventBus
  class Registry
    EVENTS = {
      "ticket.created" => {
        category: "ticket",
        subject_class: "Ticket",
        resolver: "EventBus::Recipients::TicketCreated",
        serializer: "EventBus::Serializers::Ticket",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "ticket.assigned" => {
        category: "ticket",
        subject_class: "Ticket",
        resolver: "EventBus::Recipients::TicketAssigned",
        serializer: "EventBus::Serializers::Ticket",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "ticket.state_changed" => {
        category: "ticket",
        subject_class: "Ticket",
        resolver: "EventBus::Recipients::TicketStatChanged",
        serializer: "EventBus::Serializers::Ticket",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "ticket.collaborator_added" => {
        category: "ticket",
        subject_class: "Ticket",
        resolver: "EventBus::Recipients::TicketCollaboratorAdded",
        serializer: "EventBus::Serializers::Ticket",
        default_channels: %w[database webhook],
        configurable: true
      },
      "ticket.bulk_updated" => {
        category: "ticket",
        subject_class: "Ticket",
        resolver: "EventBus::Recipients::TicketBulkUpdated",
        serializer: "EventBus::Serializers::Ticket",
        default_channels: %w[database],
        configurable: true
      },
      "note.created" => {
        category: "note",
        subject_class: "Note",
        resolver: "EventBus::Recipients::NoteCreated",
        serializer: "EventBus::Serializers::Note",
        default_channels: %w[database email],
        configurable: true
      },
      "pull_request.created" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestCreated",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "pull_request.reopened" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestReopened",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "pull_request.closed" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestClosed",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email webhook],
        configurable: true
      },
      "pull_request.merged" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestMerged",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email webhook],
        configurable: true
      },
      # pull_request.created/reopened/closed/merged above already carry webhook channel
      "pull_request.assigned" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestAssigned",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email],
        configurable: true
      },
      "pull_request.review_requested" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestReviewRequested",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database email],
        configurable: true
      },
      "pull_request.recheck_requested" => {
        category: "pull_request",
        subject_class: "PullRequest",
        resolver: "EventBus::Recipients::PullRequestRecheckRequested",
        serializer: "EventBus::Serializers::PullRequest",
        default_channels: %w[database],
        configurable: true
      },
      "repo.push" => {
        category: "repo",
        subject_class: "Event",
        resolver: "EventBus::Recipients::RepoPush",
        serializer: "EventBus::Serializers::RepoPush",
        default_channels: %w[webhook],
        configurable: true
      },
      "repo.release_created" => {
        category: "repo",
        subject_class: "Release",
        resolver: "EventBus::Recipients::RepoReleaseCreated",
        serializer: "EventBus::Serializers::RepoRelease",
        default_channels: %w[database webhook],
        configurable: true
      },
      "wiki.document_mentioned" => {
        category: "wiki",
        subject_class: "WikiNode",
        resolver: "EventBus::Recipients::WikiDocumentMentioned",
        serializer: "EventBus::Serializers::WikiDocument",
        default_channels: %w[database],
        configurable: true
      },
      "team.member_changed" => {
        category: "team",
        subject_class: "TeamMember",
        resolver: "EventBus::Recipients::TeamMemberChanged",
        serializer: "EventBus::Serializers::TeamMember",
        default_channels: %w[database email],
        configurable: true
      },
      "team.member_added" => {
        category: "team",
        subject_class: "TeamMember",
        resolver: "EventBus::Recipients::TeamMemberAdded",
        serializer: "EventBus::Serializers::TeamMember",
        default_channels: %w[database email],
        configurable: true
      },
      "team.member_removed" => {
        category: "team",
        subject_class: "TeamMember",
        resolver: "EventBus::Recipients::TeamMemberRemoved",
        serializer: "EventBus::Serializers::TeamMember",
        default_channels: %w[database email],
        configurable: true
      },
      "team.member_role_changed" => {
        category: "team",
        subject_class: "TeamMember",
        resolver: "EventBus::Recipients::TeamMemberRoleChanged",
        serializer: "EventBus::Serializers::TeamMember",
        default_channels: %w[database email],
        configurable: true
      },
      "system.ssh_key_added" => {
        category: "system",
        subject_class: "Key",
        resolver: "EventBus::Recipients::SystemSshKeyAdded",
        serializer: "EventBus::Serializers::SystemSshKey",
        default_channels: %w[email],
        configurable: false
      },
      "ci.pipeline_succeeded" => {
        category: "ci",
        subject_class: "CheckRun",
        resolver: "EventBus::Recipients::CiPipelineSucceeded",
        serializer: "EventBus::Serializers::CiPipeline",
        default_channels: %w[database webhook],
        configurable: true
      },
      "ci.pipeline_failed" => {
        category: "ci",
        subject_class: "CheckRun",
        resolver: "EventBus::Recipients::CiPipelineFailed",
        serializer: "EventBus::Serializers::CiPipeline",
        default_channels: %w[database webhook],
        configurable: true
      },
      "system.notice" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemNotice",
        serializer:       "EventBus::Serializers::SystemNotice",
        default_channels: %w[database],
        configurable:     false
      },
      "system.namespace_path_changed" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemNamespacePathChanged",
        serializer:       "EventBus::Serializers::SystemNamespacePathChanged",
        default_channels: %w[email],
        configurable:     false
      },
      "system.team_destroyed" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemTeamDestroyed",
        serializer:       "EventBus::Serializers::SystemTeamDestroyed",
        default_channels: %w[email],
        configurable:     false
      },
      "system.email_binding" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemEmailBinding",
        serializer:       "EventBus::Serializers::SystemEmailBinding",
        default_channels: %w[email],
        configurable:     false
      },
      "system.access_token_created" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemAccessTokenCreated",
        serializer:       "EventBus::Serializers::SystemAccessToken",
        default_channels: %w[email],
        configurable:     false
      },
      "system.access_token_regenerated" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemAccessTokenRegenerated",
        serializer:       "EventBus::Serializers::SystemAccessToken",
        default_channels: %w[email],
        configurable:     false
      },
      "system.access_token_scopes_changed" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemAccessTokenScopesChanged",
        serializer:       "EventBus::Serializers::SystemAccessToken",
        default_channels: %w[email],
        configurable:     false
      },
      "system.team_created" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemTeamCreated",
        serializer:       "EventBus::Serializers::SystemTeamCreated",
        default_channels: %w[email],
        configurable:     false
      },
      "system.user_password_reset" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemUserPasswordReset",
        serializer:       "EventBus::Serializers::SystemUserPasswordReset",
        default_channels: %w[email],
        configurable:     false
      },
      "system.repo_moved" => {
        category:         "system",
        subject_class:    nil,
        resolver:         "EventBus::Recipients::SystemRepoMoved",
        serializer:       "EventBus::Serializers::SystemRepoMoved",
        default_channels: %w[email],
        configurable:     false
      },

      # ── Webhook-only fine-grained events ───────────────────────────────
      # These events are only delivered via the webhook channel.
      # Resolver/serializer are shared stubs — payload is built by
      # Dispatcher::Webhooks::PayloadBuilder from the AR subject.

      # Sprint
      "sprint.created"  => { category: "sprint", subject_class: "ScrumSprint", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "sprint.started"  => { category: "sprint", subject_class: "ScrumSprint", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "sprint.finished" => { category: "sprint", subject_class: "ScrumSprint", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },

      # Repo fine-grained
      "repo.push_code"      => { category: "repo", subject_class: "Event",  resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.push_branch"    => { category: "repo", subject_class: "Event",  resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.delete_branch"  => { category: "repo", subject_class: "Event",  resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.push_tag"       => { category: "repo", subject_class: "Event",  resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.delete_tag"     => { category: "repo", subject_class: "Event",  resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.comment"        => { category: "repo", subject_class: "Note",   resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "repo.comment_commit" => { category: "repo", subject_class: "Note",   resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },

      # Pull request fine-grained
      "pull_request.reviewer_assigned"   => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.reviewer_unassigned" => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.review_passed"       => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.ticket_updated"      => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.push_code"           => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.commented"           => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.label_updated"       => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.draft_set"           => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "pull_request.draft_cancelled"     => { category: "pull_request", subject_class: "PullRequest", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },

      # Ticket fine-grained (ticket.created/assigned/state_changed/collaborator_added already above)
      "ticket.imported"             => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.deleted"              => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.commented"            => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.unassigned"           => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.collaborator_removed" => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.type_changed"         => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.plan_time_changed"    => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.duration_changed"     => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.file_uploaded"        => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.file_deleted"         => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true },
      "ticket.overdue"              => { category: "ticket", subject_class: "Ticket", resolver: "EventBus::Recipients::WebhookOnly", serializer: "EventBus::Serializers::WebhookEvent", default_channels: %w[webhook], configurable: true }
    }.freeze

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
