# frozen_string_literal: true

module Repos
  # Counts of a namespace's repositories, for the repo list's header filters
  # and for the Repositories tab's flyout menu.
  class OverviewService
    attr_reader :repos

    # repos - unfiltered, unpaginated Repo relation of the namespace
    def initialize(repos)
      @repos = repos.unscope(:order, :limit, :offset)
    end

    # { total:, public:, private:, archived: }
    def counts
      by_visibility = repos.group('repos.visibility').count
      {
        total:    by_visibility.values.sum,
        public:   by_visibility['public'].to_i,
        private:  by_visibility['private'].to_i,
        archived: repos.archived.count
      }
    end
  end
end
