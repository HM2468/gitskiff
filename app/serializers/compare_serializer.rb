# frozen_string_literal: true

# base...head comparison (Compare): commits reachable from head but not base
# and the combined diff. Commit and file lists are capped at PAGE_SIZE_MAX;
# the totals tell whether they were cut.
class CompareSerializer
  include Alba::Resource
  include PageSizes

  attribute(:base_sha)       { |c| c.start_commit_sha }
  attribute(:head_sha)       { |c| c.head_commit_sha }
  attribute(:merge_base_sha) { |c| c.base_commit_sha }
  attribute(:total_commits)  { |c| c.commits.size }
  attribute(:commits) do |c|
    CommitSerializer.new(c.commits.first(PAGE_SIZE_MAX), params:).to_h
  end
  attribute(:total_files) { |c| diff_files(c).size }
  attribute(:files) do |c|
    DiffFileSerializer.new(diff_files(c).first(PAGE_SIZE_MAX), params:).to_h
  end

  private

  def diff_files(compare)
    @diff_files ||= compare.diffs(expanded: true).diff_files.to_a
  end
end
