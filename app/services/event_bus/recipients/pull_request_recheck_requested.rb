# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestRecheckRequested < Base
      private

      def collect
        add(subject.author, 'author')
      end
    end
  end
end
