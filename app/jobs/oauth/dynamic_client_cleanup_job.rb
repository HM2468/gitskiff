# frozen_string_literal: true

module Oauth
  # Daily sweep of dynamically registered OAuth clients (RFC 7591) nobody
  # uses: older than a day and without an unrevoked token created or used
  # within the SystemSetting :retention oauth_dynamic_client_days. Destroying a client
  # drops its grants and tokens (Doorkeeper dependent: :delete_all).
  class DynamicClientCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    # Time a fresh registration gets to complete its first authorization
    GRACE_PERIOD = 1.day

    def perform
      active_since = SystemSetting.get(:retention, :oauth_dynamic_client_days).days.ago
      in_use = OauthAccessToken.where(revoked_at: nil)
                               .where('GREATEST(created_at, last_used_at) > ?', active_since)
                               .select(:application_id)

      OauthApplication.dynamically_registered
                      .where(created_at: ...GRACE_PERIOD.ago)
                      .where.not(id: in_use)
                      .find_each(&:destroy)
    end
  end
end
