# frozen_string_literal: true

# Gitaly note: JV: no RPC's here.

module GitObject
  class Compare
    attr_reader :start, :head, :straight

    def initialize(repository, start, head, straight: false)
      @repository = repository
      @straight = straight

      if start.present? && head.present?
        @start = GitObject::Commit.find(repository, start.strip)
        @head = GitObject::Commit.find(repository, head.strip)
      end
    end

    def complete?
      start && head
    end

    def same?
      complete? && start_sha == head_sha
    end

    def start_sha
      start&.id
    end

    def head_sha
      head&.id
    end

    def base_sha
      return @base_sha if defined?(@base_sha)
      return @base_sha = nil unless complete?
      return @base_sha = start_sha if same?

      @base_sha = @repository.merge_base(start_sha, head_sha)
    end

    def base
      return @base if defined?(@base)
      return @base = nil unless base_sha
      return @base = start if same? || base_sha == start_sha

      @base = GitObject::Commit.find(@repository, base_sha)
    end

    def commits(pagination_params = {})
      @commit_params ||= pagination_params
      return @commits if defined?(@commits) && @commit_params == pagination_params
      return @commits = [] if !complete? || same?

      @commits = GitObject::Commit.between(@repository, start_sha, head_sha, pagination_params)
    end

    def commit_count
      return @commit_count if defined?(@commit_count)
      return @commit_count = 0 if !complete? || same?

      @commit_count = @repository.count_commits_between(start_sha, head_sha)
    end

    def diffs(options = {})
      return GitObject::DiffCollection.new([]) if !complete? || same?

      paths = options.delete(:paths) || []
      options[:straight] = true
      if @straight
        GitObject::Diff.between(@repository, start_sha, head_sha, options, *paths)
      else
        GitObject::Diff.between(@repository, base_sha, head_sha, options, *paths)
      end
    end

    def can_be_merged?
      return false unless complete? && base_sha
      return true if same?

      @repository.can_be_merged?(start_sha, head_sha)
    end
  end
end
