# frozen_string_literal: true

class TeamSerializer
  include Alba::Resource

  attributes :id, :name, :path
  attribute(:avatar_url) { |o| o.avatar_url }
  attribute(:show_link) { |o| "/#{o.path}" }
end
