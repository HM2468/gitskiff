# frozen_string_literal: true

module EventBus
  module Recipients
    # Password-reset mail may go to multiple addresses (primary + secondary).
    # The actual to: list is in metadata["emails"]; we return the User so a
    # single delivery record is created and PreferenceFilter can run.
    class SystemUserPasswordReset < Base
      def call
        [ User.find_by(id: event.metadata['user_id']) ].compact
      end
    end
  end
end
