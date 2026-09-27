# frozen_string_literal: true

# Inline review thread anchored to a diff line (DiffPosition). Line numbers
# are 1-based; `old_line` is null for added lines and `new_line` for removed
# ones. `start_*` mark the first line of a multi-line selection.
class DiffThreadSerializer
  include Alba::Resource

  attributes :id, :old_path, :new_path, :old_line, :new_line, :start_old_line, :start_new_line,
             :base_sha, :start_sha, :head_sha, :diff_hunk
  attribute(:resolved)    { |d| d.resolved_state }
  attribute(:resolved_at) { |d| d.resolved_state ? d.resolved_at : nil }
  attribute(:resolved_by) { |d| d.resolved_state ? UserSerializer.represent(d.resolved_user) : nil }
  attribute(:outdated)    { |d| d.outdated? }
end
