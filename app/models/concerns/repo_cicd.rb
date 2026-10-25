# frozen_string_literal: true

module RepoCicd
  extend ActiveSupport::Concern

  included do
    before_update :guard_cicd_transfer
    after_update :disable_transferred_cicd_bindings
  end

  private

  def guard_cicd_transfer
    return unless will_save_change_to_namespace_id? || will_save_change_to_team_id?
    return unless Cicd::RepositoryAccess.available?

    if Cicd::RepositoryAccess.busy?(check_runs) || deployments.where(status: %w[queued in_progress]).exists?
      errors.add(:base, I18n.t('cicd.errors.busy'))
      throw :abort
    end
  end

  def disable_transferred_cicd_bindings
    return unless saved_change_to_namespace_id? || saved_change_to_team_id?
    return unless Cicd::RepositoryAccess.available?

    cicd_integration_repos.where(enabled: true).update_all(enabled: false, updated_at: Time.current)
  end
end
