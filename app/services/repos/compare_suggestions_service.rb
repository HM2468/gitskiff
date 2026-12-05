# frozen_string_literal: true

module Repos
  # Branches worth comparing with a base ref: the most recently updated ones
  # that have commits the base does not have. The compare page offers them as
  # starting points when its two refs give nothing to show.
  #
  # Usage:
  #   result = Repos::CompareSuggestionsService.new(repo, current_user, base: 'master').call
  #   result.payload # => { suggestions: [{ name:, message:, committed_date:, ahead:, behind: }] }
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

    # Probes the candidates in turn and stops once the list is full
    def suggestions(base_sha)
      picks = []
      candidates.each do |branch|
        pick = suggestion(branch, base_sha)
        picks << pick if pick
        break if picks.size == PAGE_SIZE_SM
      end
      picks
    end

    # The most recently updated branches other than the base. Only these are
    # probed: each probe is one commit count.
    def candidates
      Gitskiff::BranchesQueryService.new(repository, sort: 'updated_desc')
                                    .fetch_branches_by_state['all']
                                    .reject { |branch| branch.name == base }
                                    .first(PAGE_SIZE_ML)
    end

    # nil when there is nothing to show against the base: the branch points at
    # the base commit or is fully contained in it
    def suggestion(branch, base_sha)
      commit = branch.dereferenced_target
      return unless commit

      behind, ahead = repository.diverging_commit_counts(base_sha, commit.id)
      return unless ahead.positive?

      {
        name:           branch.name,
        message:        commit.safe_message.lines.first&.strip,
        committed_date: commit.committed_date,
        ahead:,
        behind:
      }
    rescue => e
      Gitskiff::AppLogger.warn("#{self.class.name}: branch #{branch.name} skipped: #{e.message}")
      nil
    end
  end
end
