# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestCreated < Base
      def call
        pr = subject
        users = []
        users += pr.reviewer_users.to_a
        filter(users)
      end
    end
  end
end
