# frozen_string_literal: true

module Repos
  class SummaryService < Service::RepoBase
    def initialize(repo, current_user, ref: nil)
      super(repo, current_user)
      @ref = ref.presence || repo.default_branch
    end

    def call
      exists = repository.exists?

      {
        ref:                 @ref,
        default_branch:      repo.default_branch,
        commits_count:       exists ? repository.commit_count(@ref) : 0,
        # The names are listed once per request and reused to split ref/path
        branches_count:      exists ? repository.branch_names.length : 0,
        tags_count:          exists ? repository.tags.length : 0,
        releases_count:      repo.releases_count,
        contributors_count:  exists ? repository.contributors(@ref).length : 0,
        languages:           serialize_languages,
        https_url:           repo.http_url_to_repo,
        ssh_url:             repo.ssh_url_to_repo,
        can_admin_file:      can?(current_user, :push_code, repo),
        can_create_ticket:   can?(current_user, :create_ticket, repo),
        can_download_zip:    exists && !repo.empty_repo? && can?(current_user, :download_code, repo),
        web_edit_enabled: repo.web_edit_enabled?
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
