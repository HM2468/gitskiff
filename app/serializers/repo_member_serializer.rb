# frozen_string_literal: true

class RepoMemberSerializer
  include Alba::Resource

  attributes :id, :repo_id, :user_id, :access_level, :invited_by_id, :created_at

  attribute(:username) { |o| o.user.username }
  attribute(:name) { |o| o.user.name }
  attribute(:avatar_url) { |o| o.user.avatar_url }
end
