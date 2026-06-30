# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestReopened < Base
      def call
        pr = subject
        users = []
        users << pr.author
        users << pr.assigned_user if pr.assigned_user
        filter(users)
      end
    end
  end
end
