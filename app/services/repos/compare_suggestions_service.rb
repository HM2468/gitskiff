# frozen_string_literal: true

module Repos
  # Refs worth comparing with a base ref: the most recently updated branches
  # and tags with commits and file changes on the compare side. The compare page
  # offers them as starting points when its two refs give nothing to show.
  #
  # Usage:
  #   result = Repos::CompareSuggestionsService.new(repo, current_user, base: 'master').call
  #   result.payload # => { suggestions: [{ name:, kind:, message:, committed_date:, ahead:, behind: }] }
  class CompareSuggestionsService < Service::RepoBase
    def call
      base_sha = repository.commit(base)&.id
      return success(payload: { suggestions: [] }) unless base_sha

      success(payload: { suggestions: suggestions(base_sha) })
    end

    private

    def base
      params[:base].to_s.strip
    end

    # Probes the candidates in turn, most recently updated first, and stops
    # once the list is full
    def suggestions(base_sha)
      picks = []
      candidates.each do |ref, kind|
        pick = suggestion(ref, kind, base_sha)
        picks << pick if pick
        break if picks.size == PAGE_SIZE_SM
      end
      picks
    end

    # The most recently updated branches and tags other than the base, newest
    # first. Only these are probed for commits and file changes.
    def candidates
      (recent(branches, 'branch') + recent(tags, 'tag'))
        .sort_by { |ref, _| -ref.dereferenced_target.committed_date.to_i }
    end

    # The most recently updated refs of one kind, as [ref, kind] pairs
    def recent(refs, kind)
      refs.reject { |ref| ref.name == base || ref.dereferenced_target.nil? }
         .first(PAGE_SIZE_ML)
         .map { |ref| [ ref, kind ] }
    end

    def branches
      Gitskiff::BranchesQueryService.new(repository, sort: 'updated_desc').fetch_branches_by_state['all']
    end

    # Newest first, and without tags whose target is missing
    def tags
      repository.tags
    end

    # Use the same merge-base-to-head comparison as the suggestion link.
    def suggestion(ref, kind, base_sha)
      commit = ref.dereferenced_target
      behind, ahead = repository.diverging_commit_counts(base_sha, commit.id)
      return unless ahead.positive?

      raw_repository = repository.raw_repository
      diff_base = behind.zero? ? base_sha : raw_repository.merge_base(base_sha, commit.id)
      return if diff_base.blank? || raw_repository.diff_deltas(diff_base, commit.id).empty?

      {
        name:           ref.name,
        kind:,
        message:        commit.safe_message.strip,
        committed_date: commit.committed_date,
        ahead:,
        behind:
      }
    rescue => e
      Gitskiff::AppLogger.warn("#{self.class.name}: #{kind} #{ref.name} skipped: #{e.message}")
      nil
    end
  end
end
