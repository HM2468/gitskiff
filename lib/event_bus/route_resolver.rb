# frozen_string_literal: true

module EventBus
  class RouteResolver
    def self.webhook_targets(event)
      hooks = candidate_hooks(event)
      hooks.joins(:web_hook_infos)
           .where(web_hook_infos: { event_key: event.event_key })
           .distinct
           .to_a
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
          notify_routes: { event_key: [event.event_key, "*"], enabled: true }
        )
    end

    private_class_method def self.candidate_hooks(event)
      subject = event.subject
      scope   = WebHook.active

      repo = subject.respond_to?(:repo) ? subject.repo : nil
      team = event.team

      if repo && team
        scope.where(repo_id: repo.id).or(scope.where(team_id: team.id))
      elsif repo
        scope.where(repo_id: repo.id)
      elsif team
        scope.where(team_id: team.id)
      else
        WebHook.none
      end
    end
  end
end
