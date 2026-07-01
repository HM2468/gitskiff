# frozen_string_literal: true

module EventBus
  module Recipients
    # No single User recipient — addresses are embedded in metadata.
    # Fanout still needs a non-empty list to create deliveries; we return
    # a sentinel User (the account owner) so the delivery record is created,
    # and the mailer reads the real to/cc list from payload[:email_addresses].
    class SystemEmailBinding < Base
      def call
        [ User.find_by(id: event.metadata['user_id']) ].compact
      end
    end
  end
end
