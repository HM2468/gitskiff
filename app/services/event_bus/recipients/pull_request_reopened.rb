# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestReopened < Base
      private

      def collect
        add(subject.author, 'author')
      end
    end
  end
end
