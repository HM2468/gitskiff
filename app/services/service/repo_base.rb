# frozen_string_literal: true

module Service
  # Base class for services that operate on a git repository.
  #
  # Provides everything in Service::Base plus:
  #   - repo accessor
  #   - repository delegation to the Gitaly repository object
  #   - StrongMemoize for lazy-computed instance values
  #   - Standard constructor: (repo, current_user = nil, params = {})
  class RepoBase < Base
    include Gitskiff::Utils::StrongMemoize

    attr_reader :repo

    def initialize(repo, current_user = nil, params = {})
      @repo         = repo
      @current_user = current_user
      @params       = params.dup
    end

    # Delegates to repo.repository (the Gitaly Repository object).
    delegate :repository, to: :repo
  end
end
