# frozen_string_literal: true

module GitObject
  class CommitStats
    attr_reader :id, :additions, :deletions, :total

    class << self
      def lazy(repository, commit_id)
        commit_id = commit_id.id
        BatchLoader.for(commit_id).batch(key: repository) do |commit_ids, loader, args|
          batch(args[:key], commit_ids).each do |commit_id, stat|
            loader.call(commit_id, stat)
          end
        end
      end

      def batch(repository, commit_ids)
        repository.gitaly_commit_client.commits_stats(commit_ids)
      end
    end

    def initialize(id:, additions:, deletions:)
      @id = id
      @additions = additions
      @deletions = deletions
      @total = additions + deletions
    end
  end
end
