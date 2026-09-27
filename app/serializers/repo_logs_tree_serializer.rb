# frozen_string_literal: true

# Latest commit per directory entry (Repos::LogsTreeService payload), used by
# the Web tree view and the API.
class RepoLogsTreeSerializer
  include Alba::Resource

  attributes :path, :commit_count, :has_more, :limit, :logs_tree
end
