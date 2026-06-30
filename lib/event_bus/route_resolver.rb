# frozen_string_literal: true

module EventBus
  class RouteResolver
    def self.webhook_targets(event)
      team = event.team
      subject = event.subject

      hooks = []

      if subject.respond_to?(:repo) && subject.repo
        repo = subject.repo
        hooks += repo.hooks.active.to_a rescue []
      end

      if team
        hooks += team.hooks.active.to_a rescue []
      end

      hooks.uniq
    end

    def self.integration_targets(event)
      team = event.team
      return [] unless team

      NotifyRoute
        .joins(:notify_integration)
        .where(
          notify_integrations: { team_id: team.id, enabled: true },
          notify_routes: { event_key: [ event.event_key, "*" ], enabled: true }
        )
    end
  end
end
