# frozen_string_literal: true

module Repos
  class SummaryService < BaseService
    def initialize(repo, current_user, ref: nil)
      super(repo, current_user)
      @ref = ref.presence || repo.default_branch
    end

    def execute
      {
        ref:                 @ref,
        default_branch:      repo.default_branch,
        commits_count:       repository.commit_count(@ref),
        branches_count:      repository.branches.length,
        tags_count:          repository.tags.length,
        releases_count:      repo.releases_count,
        contributors_count:  repo.repo_info&.contributors_count.to_i,
        languages:           serialize_languages,
        https_url:           repo.http_url_to_repo,
        ssh_url:             repo.ssh_url_to_repo,
        can_admin_file:      can?(current_user, :push_code, repo),
        can_create_ticket:   can?(current_user, :create_ticket, repo),
        can_download_zip:    !repo.empty_repo? && can?(current_user, :download_code, repo),
        online_edit_enabled: repo.repo_info&.online_edit_enabled
      }
    end

    private

    def serialize_languages
      langs = repo.lang_stats.is_a?(Array) ? repo.lang_stats : []
      langs.map do |lang|
        { language: lang[:language], color: lang[:color], percent: lang[:percent].to_f.round(1) }
      end
    end
  end
end
