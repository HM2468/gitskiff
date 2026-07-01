# frozen_string_literal: true

module EventBus
  class RouteResolver
    def self.webhook_targets(event)
      scope = WebHook.active.for_event(event.event_key)

      subject = event.subject
      repo    = subject.respond_to?(:repo) ? subject.repo : nil
      team_id = event.team_id

      result = if repo && team_id
        scope.where(repo_id: repo.id)
             .or(scope.where(repo_id: nil, team_id:))
               elsif repo
        scope.where(repo_id: repo.id)
               elsif team_id
        scope.where(team_id:, repo_id: nil)
               else
        WebHook.none
               end

      result.to_a
    rescue => e
      Gitskiff::AppLogger.error "RouteResolver#webhook_targets failed for #{event.event_key}: #{e.message}"
      []
    end

    def self.integration_targets(event)
      team = event.team
      return [] unless team

      NotifyRoute
        .joins(:notify_integration)
        .where(
          notify_integrations: { team_id: team.id, enabled: true },
          notify_routes: { event_key: [ event.event_key, '*' ], enabled: true }
        )
    end
  end
end
