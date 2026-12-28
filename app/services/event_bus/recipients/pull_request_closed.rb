# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestClosed < Base
      private

      def collect
        add(subject.author, 'author')
      end
    end
  end
end
