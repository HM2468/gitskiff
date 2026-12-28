# frozen_string_literal: true

module EventBus
  module Recipients
    # No single User recipient — addresses are embedded in metadata.
    # Fanout still needs a non-empty list to create deliveries; we return
    # a sentinel User (the account owner) so the delivery record is created,
    # and the mailer reads the real to/cc list from payload[:email_addresses].
    class SystemEmailBinding < Base
      private

      def collect
        add(metadata_user('user_id'), 'account')
      end

      def exclude_actor? = false
    end
  end
end
