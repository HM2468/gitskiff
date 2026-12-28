# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module SprintEntity
        extend self
        include Base

        def build(sprint)
          return nil unless sprint
          {
            type:         'Sprint',
            id:           sprint.id,
            title:        sprint.title,
            status:       sprint.status,
            start_date:   sprint.start_date&.iso8601,
            end_date:     sprint.end_date&.iso8601,
            started_at:   sprint.started_at&.iso8601,
            completed_at: sprint.completed_at&.iso8601,
            url:          sprint_url(sprint)
          }
        end

        private

        def sprint_url(sprint)
          team_sprint_url(team_param(sprint.team), sprint.id)
        end
      end
    end
  end
end
