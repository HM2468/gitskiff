# frozen_string_literal: true

class TeamSerializer
  include Alba::Resource

  attributes :id, :name, :path
  attribute(:avatar_url) { |o| o.avatar_url }
  attribute(:show_link)   { |o| ProUrl.dashboard(o) }
  attribute(:manage_link) { |o| ProUrl.admin(o) }
end
