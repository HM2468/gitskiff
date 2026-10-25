# frozen_string_literal: true

module Cicd
  # Serializes configuration edits with affected repositories. No provider calls.
  class Configuration
    def self.save_integration(integration, attributes)
      integration.with_lock do
        integration.assign_attributes(attributes)
        if integration.enabled_in_database && !integration.enabled?
          repos = Repo.joins(:namespace).where(id: integration.integration_repos.select(:repo_id),
            team_id: integration.scope_id, namespaces: { kind: 'team', entity_id: integration.scope_id }).order(:id).lock.to_a
          if repos.any? { |repo| busy_repo?(repo) }
            integration.errors.add(:base, I18n.t('cicd.errors.busy'))
            return false
          end
        end
        integration.save
      end
    end

    def self.save_binding(binding, attributes)
      binding.integration.with_lock do
        binding.repo.with_lock do
          binding.assign_attributes(attributes)
          if binding.persisted? && binding.enabled_in_database && !binding.enabled? && busy_repo?(binding.repo)
            binding.errors.add(:base, I18n.t('cicd.errors.busy'))
            return false
          end
          binding.save
        end
      end
    end

    def self.busy_repo?(repo)
      RepositoryAccess.busy?(repo.check_runs) || repo.deployments.where(status: %w[queued in_progress]).exists?
    end
  end
end
