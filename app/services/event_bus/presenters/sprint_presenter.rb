# frozen_string_literal: true

module EventBus
  module Presenters
    class SprintPresenter < Base
      private

      def build_title
        case event_key
        when 'sprint.created', 'sprint.started', 'sprint.finished'
          t(event_key, actor: actor_name, title: subject['title'])
        else
          super
        end
      end
    end
  end
end
