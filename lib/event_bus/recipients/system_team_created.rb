# frozen_string_literal: true

module EventBus
  module Recipients
    # new_team mail goes to a configurable admin address stored in Setting,
    # not a specific User row.  Return the team owner so the delivery record
    # is created; the mailer reads Setting.get_value(Setting::NEW_TEAM) itself.
    class SystemTeamCreated < Base
      private

      def collect
        add(metadata_user('owner_id'), 'owner')
      end

      def exclude_actor? = false
    end
  end
end
