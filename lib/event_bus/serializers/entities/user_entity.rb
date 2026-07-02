# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module UserEntity
        extend self
        include Base

        def build(user, team: nil)
          return nil unless user

          member = team&.member(user.id) if team
          {
            id:         user.id,
            name:       user.name,
            username:   user.username,
            email:      user.email,
            avatar_url: user.avatar_url(is_url: true),
            url:        user_url(user),
            remark:     member&.remark
          }.compact
        end
      end
    end
  end
end
