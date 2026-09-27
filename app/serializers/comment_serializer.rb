# frozen_string_literal: true

# Pull request comment. Replies point at their thread root through
# `parent_id` / `root_id` (one reply level). Inline comments carry the diff
# `thread` they belong to; conversation comments have `thread: null`.
class CommentSerializer
  include Alba::Resource

  attributes :id, :body, :parent_id, :root_id, :commit_id, :created_at, :updated_at
  attribute(:thread_id) { |c| c.diff_position_id }
  one :author, resource: UserSerializer
  one :diff_position, key: :thread, resource: DiffThreadSerializer
end
