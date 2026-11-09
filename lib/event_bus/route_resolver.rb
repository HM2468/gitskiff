# frozen_string_literal: true

module EventBus
  class RouteResolver
    def self.webhook_targets(event)
      scope = WebHook.active.for_event(event.event_key)

      repo_id = event.repo_id
      team_id = event.team_id
      return [] unless repo_id || team_id
      return scope.where(team_id:, repo_id: nil).to_a unless repo_id
      return scope.where(repo_id:).to_a unless team_id

      scope.where(repo_id:).or(scope.where(repo_id: nil, team_id:)).to_a
    end

    def self.integration_targets(event)
      team = event.team
      return [] unless team && Registry.fetch!(event.event_key)[:integrations]

      NotifyRoute
        .joins(:notify_integration)
        .where(
          notify_integrations: { team_id: team.id, enabled: true },
          notify_routes: { event_key: [ event.event_key, '*' ], enabled: true }
        )
    end
  end
end
