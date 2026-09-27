# frozen_string_literal: true

# One changed file of a commit / compare / pull request (Diff::File). `patch`
# is the unified diff text; it is null when the file is too large or collapsed.
class DiffFileSerializer
  include Alba::Resource

  attributes :old_path, :new_path, :a_mode, :b_mode
  attribute(:status) do |f|
    if f.new_file? then 'added'
    elsif f.deleted_file? then 'deleted'
    elsif f.renamed_file? then 'renamed'
    else 'modified'
    end
  end
  attribute(:additions)    { |f| f.added_lines }
  attribute(:deletions)    { |f| f.removed_lines }
  attribute(:binary)       { |f| f.has_binary_notice? }
  attribute(:too_large)    { |f| f.too_large? }
  attribute(:collapsed)    { |f| f.collapsed? }
  attribute(:patch)        { |f| f.too_large? || f.collapsed? ? nil : f.raw_diff }
end
