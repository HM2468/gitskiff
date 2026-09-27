# frozen_string_literal: true

class LabelSerializer
  include Alba::Resource

  attributes :id, :name, :color, :description, :serial
end
