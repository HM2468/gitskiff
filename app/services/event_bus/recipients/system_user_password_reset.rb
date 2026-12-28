# frozen_string_literal: true

module EventBus
  module Recipients
    # Password-reset mail may go to multiple addresses (primary + secondary).
    # The actual to: list is in metadata["emails"]; we return the User so a
    # single delivery record is created and PreferenceFilter can run.
    class SystemUserPasswordReset < Base
      private

      def collect
        add(metadata_user('user_id'), 'account')
      end

      def exclude_actor? = false
    end
  end
end
