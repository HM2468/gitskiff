# frozen_string_literal: true

class Compare
  delegate :complete?, :same?, :head, :base, :can_be_merged?, to: :@compare

  attr_reader :repo

  def self.decorate(compre, repo)
    if compare.is_a?(Compare)
      compre
    else
      self.new(compare, repo)
    end
  end

  def initialize(compare, repo, base_sha: nil, straight: false)
    @compare = compare
    @repo = repo
    @base_sha = base_sha
    @straight = straight
  end

  def commits(pagination_params = {})
    @commit_params ||= pagination_params
    @commits = if @commit_params == pagination_params && @commits.present?
      @commits
               else
      Commit.decorate(@compare.commits(pagination_params), repo)
               end
  end

  def commit_count
    @commit_count ||= @compare.commit_count
  end

  def start_commit
    return @start_commit if defined?(@start_commit)

    commit = @compare.start
    @start_commit = commit ? ::Commit.new(commit) : nil
  end

  def head_commit
    return @head_commit if defined?(@head_commit)

    commit = @compare.head
    @head_commit = commit ? ::Commit.new(commit) : nil
  end

  alias_method :commit, :head_commit

  def base_commit
    return @base_commit if defined?(@base_commit)

    commit = @compare.base
    @base_commit = commit ? ::Commit.new(commit) : nil
  end

  def start_commit_sha
    @compare.start_sha
  end

  def base_commit_sha
    @compare.base_sha
  end

  def head_commit_sha
    @compare.head_sha
  end

  def raw_diffs(*args)
    @compare.diffs(*args)
  end

  def diffs(diff_options = nil)
    Diff::FileCollection::Compare.new(
      self,
      repo:,
      diff_options:)
  end

  def diff_refs
    Diff::DiffRefs.new(
      base_sha: @straight ? start_commit_sha : base_commit_sha,
      start_sha: start_commit_sha,
      head_sha: head_commit_sha)
  end
end
