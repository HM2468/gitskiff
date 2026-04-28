# frozen_string_literal: true

class RepoLogsTreeSerializer
  def initialize(data)
    @data = data
  end

  def as_json
    @data.slice(:path, :commit_count, :has_more, :limit, :logs_tree)
         .transform_keys(&:to_s)
  end
end
