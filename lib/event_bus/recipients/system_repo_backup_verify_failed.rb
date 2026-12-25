# frozen_string_literal: true

module EventBus
  module Recipients
    # The super admins: a repository backup that does not restore is the
    # instance's problem, not a repository member's
    class SystemRepoBackupVerifyFailed < Base
      private

      def collect
        bit = User::ADMINS[:SUPER_ADMIN]
        add(User.active.where('role & ? = ?', bit, bit).to_a, 'account')
      end

      def exclude_actor? = false
    end
  end
end
