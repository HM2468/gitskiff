# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestMerged < Base
      private

      def collect
        add(subject.author, 'author')
        add(subject.reviewer_users.to_a, 'reviewer')
      end
    end
  end
end
