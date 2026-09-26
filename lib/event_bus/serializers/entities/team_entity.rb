# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module TeamEntity
        extend self
        include Base

        def build(team)
          return nil unless team
          {
            id:   team.id,
            name: team.name,
            path: team.path,
            url:  team_home_url(team_param(team))
          }
        end
      end
    end
  end
end
