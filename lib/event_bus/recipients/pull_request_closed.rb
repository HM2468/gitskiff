# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestClosed < Base
      def call
        pr = subject
        users = []
        users << pr.author
        filter(users)
      end
    end
  end
end
