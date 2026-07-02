# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module LabelEntity
        extend self

        def build(label)
          return nil unless label
          {
            id:    label.id,
            name:  label.name,
            color: label.color
          }
        end
      end
    end
  end
end
