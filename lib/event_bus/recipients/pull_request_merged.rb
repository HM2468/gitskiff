# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestMerged < Base
      def call
        pr = subject
        users = []
        users << pr.author
        users += pr.reviewer_users.to_a
        filter(users)
      end
    end
  end
end
