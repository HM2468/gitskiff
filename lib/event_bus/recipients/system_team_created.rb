# frozen_string_literal: true

module EventBus
  module Recipients
    # new_team mail goes to a configurable admin address stored in Setting,
    # not a specific User row.  Return the team owner so the delivery record
    # is created; the mailer reads Setting.get_value(Setting::NEW_TEAM) itself.
    class SystemTeamCreated < Base
      def call
        [ User.find_by(id: event.metadata['owner_id']) ].compact
      end
    end
  end
end
