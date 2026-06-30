# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestRecheckRequested < Base
      def call
        pr = subject
        users = []
        users << pr.author
        filter(users)
      end
    end
  end
end
