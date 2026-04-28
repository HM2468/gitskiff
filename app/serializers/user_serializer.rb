# frozen_string_literal: true

class UserSerializer
  include Alba::Resource

  attributes :id, :username, :bio
  attribute(:name)       { object.name }
  attribute(:avatar_url) { object.avatar_url }
  attribute(:href)       { "/#{object.username}" }
end
