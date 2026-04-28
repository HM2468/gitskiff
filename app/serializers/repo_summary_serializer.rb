# frozen_string_literal: true

# Thin wrapper so the API layer stays uniform (all endpoints call .new(x).as_json).
# Service already builds the exact shape; we just forward it.
class RepoSummarySerializer
  def initialize(data)
    @data = data
  end

  def as_json
    @data.slice(
      :ref, :default_branch,
      :commits_count, :branches_count, :tags_count,
      :releases_count, :contributors_count,
      :languages,
      :https_url, :ssh_url,
      :can_admin_file, :can_create_ticket, :can_download_zip,
      :online_edit_enabled
    ).transform_keys(&:to_s)
  end
end
