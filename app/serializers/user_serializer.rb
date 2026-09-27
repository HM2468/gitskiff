# frozen_string_literal: true

class UserSerializer
  include Alba::Resource

  attributes :id, :username
  attribute(:name)       { object.name }
  attribute(:avatar_url) { object.avatar_url }
  attribute(:href)       { "/#{object.username}" }

  # Fields only the user themselves may see (GET /user)
  trait :self do
    attributes :email, :created_at
  end

  # Hash representation for callers that embed user data into larger
  # payloads (conversation timeline, reactions, diff positions).
  def self.represent(user)
    return nil if user.blank?

    { id: user.id, username: user.username, name: user.name,
      avatar_url: user.avatar_url, href: "/#{user.username}" }
  end
end
