# frozen_string_literal: true

module Cicd
  # Shared capability, independent of the current user's read/action permission.
  class RepositoryAccess
    def self.team_owned?(repo)
      repo && [ nil, '', 'Repo' ].include?(repo[:type]) && repo.team_id.to_i.positive? && repo.namespace&.team? &&
        repo.namespace.entity_id == repo.team_id && Team.exists?(repo.team_id)
    end

    def self.available?
      Cicd::Integration.table_exists? && Cicd::IntegrationRepo.table_exists?
    end

    def self.bindings(repo)
      return Cicd::IntegrationRepo.none unless available? && team_owned?(repo)

      Cicd::IntegrationRepo.enabled.joins(:integration).where(repo_id: repo.id,
        cicd_integrations: { scope_type: 'team', scope_id: repo.team_id, enabled: true })
    end

    def self.enabled?(repo)
      bindings(repo).exists?
    end

    def self.busy?(scope)
      scope.where.not(status: 'completed').exists? || scope.where(reports_state: 'pending').exists?
    end
  end
end
