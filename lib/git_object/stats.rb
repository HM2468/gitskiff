# frozen_string_literal: true

module GitObject
  class Stats
    attr_reader :repository, :commit_id, :weeks

    def initialize(repository, commit_id)
      @repository = repository
      @commit_id = commit_id
      @weeks = 4
    end

    def committers
      @committers ||= cache_data_by_commit_id(:committers_) do
        repository.committers(commit_id)
      end
    end

    def authors
      @authors ||= cache_data_by_commit_id(:authors_) do
        repository.authors(commit_id)
      end
    end

    def commits_count
      repository.commit_count_by_id(commit_id)
    end

    def files_count
      cache_data_by_commit_id(:files_count) do
        repository.raw_repository.ls_files(commit_id).count
      end
    end

    def graph
      @graph ||= cache_data_by_commit_id(:graph) do
        build_graph(weeks)
      end
    end

    private

    def cache_data_by_commit_id(name, &block)
      raise 'no block' unless block_given?

      Rails.cache.fetch("stats:#{name}:#{commit_id}", expires_in: 1.day) do
        yield
      end
    end

    def build_graph(n = 4)
      from, to = (Date.current.prev_day(n*7)), Date.current

      result = from.upto(to).map do |day|
        OpenStruct.new(
          labels: day.to_fs(:date),
          commits: 0,
        )
      end

      commits = repository.log(ref: commit_id, after: from.to_time, before: to.to_time, limit: 2000)
      commits.each do |commit|
        if commit.committed_date >= from && commit.committed_date <= to.end_of_day
          result[(commit.committed_date.to_date-from).to_i].commits += 1
        end
      end
      result
    end
  end
end
