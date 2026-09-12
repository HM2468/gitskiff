class RepoMemberSerializer
  include Alba::Resource

  attributes :id, :repo_id, :user_id, :access_level, :invited_by_id, :expires_at, :created_at

  attribute(:username) { |o| o.user.username }
  attribute(:name) { |o| o.user.name }
end
