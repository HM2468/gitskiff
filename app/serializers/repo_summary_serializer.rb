# frozen_string_literal: true

# Repo detail: the RepoSerializer fields plus the Repos::SummaryService payload
# (default branch, counters, languages, clone URLs, capabilities).
#
#   RepoSummarySerializer.new(RepoSummarySerializer::Detail.new(repo, summary))
class RepoSummarySerializer < RepoSerializer
  # A repo that also answers #summary (the SummaryService hash)
  class Detail < SimpleDelegator
    attr_reader :summary

    def initialize(repo, summary)
      super(repo)
      @summary = summary
    end
  end

  SUMMARY_KEYS = %i[
    ref default_branch commits_count branches_count tags_count releases_count
    contributors_count languages https_url ssh_url can_admin_file
    can_create_ticket can_download_zip web_edit_enabled
  ].freeze

  SUMMARY_KEYS.each do |key|
    attribute(key) { |o| o.summary[key] }
  end
end
