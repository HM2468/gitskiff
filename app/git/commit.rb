# frozen_string_literal: true

class Commit
  include ActiveModel::Model
  attr_accessor :build_state

  # Safe amount of files with diffs in one commit to render
  # Used to prevent 500 error on huge commits by suppressing diff
  #
  DIFF_SAFE_FILES  = 50 unless defined?(DIFF_SAFE_FILES)
  DIFF_SAFE_LINES  = 500 unless defined?(DIFF_SAFE_LINES)
  DIFF_SAFE_FILE_SIZE = 500 * 1024 unless defined?(DIFF_SAFE_FILE_SIZE)

  # Commits above this size will not be rendered in HTML
  DIFF_HARD_LIMIT_FILES = 200 unless defined?(DIFF_HARD_LIMIT_FILES)
  DIFF_HARD_LIMIT_LINES = 50000 unless defined?(DIFF_HARD_LIMIT_LINES)

  LIMIT_COMMITS = 20_0000 unless defined?(LIMIT_COMMITS)

  COMPARE_LIMIT_SIZE = 30

  def self.decorate(commits, repo = nil)
    commits.map { |c| self.new(c, repo) }
  end

  def self.max_diff_options
    {
      max_files: DIFF_HARD_LIMIT_FILES,
      max_lines: DIFF_HARD_LIMIT_LINES
    }
  end

  attr_accessor :repo, :raw

  def initialize(raw_commit, repo = nil)
    raise 'Nil as raw commit passed' unless raw_commit
    @repo = repo
    @raw = raw_commit
    @gpg_commit ||= Gitskiff::Gpg::Signatures::Commit.new(self) if repo
  end

  def id
    @raw.sha
  end

  alias_method :oid, :id

  def short_id(length = 7)
    @raw.short_id(length)
  end

  # Returns a string describing the commit for use in a link title
  #
  # Example
  #
  #   "Commit: Alex Denisov - Repo git clone panel"
  def link_title
    "Commit: #{author_name} - #{title.encode}"
  end

  # Returns the commits title.
  #
  # Usually, the commit title is the first line of the commit message.
  # In case this first line is longer than 80 characters, it is cut off
  # after 70 characters and ellipses (`&hellp;`) are appended.
  def title
    title = safe_message
    return no_commit_message if title.blank?

    title_end = title.index(/\n/)
    if (!title_end && title.length > 80) || (title_end && title_end > 80)
      title[0..69] << '…'
    else
      title.split(/\n/, 2).first
    end
  end

  # Returns the commits description
  #
  # cut off, ellipses (`&hellp;`) are prepended to the commit message.
  def description
    description = safe_message

    title_end = description.index(/\n/)
    if (!title_end && description.length > 80) || (title_end && title_end > 80)
      +'…' << description[70..-1]
    else
      description.split(/\n/, 2)[1].try(:chomp)
    end
  end

  # Returns the complete commits title.
  #
  # Usually, the commit title is the first line of the commit message.
  def complete_title
    complete_title = safe_message
    return no_commit_message if complete_title.blank?
    complete_title_end = complete_title.index(/\n/)
    return complete_title unless complete_title_end
    complete_title.split(/\n/, 2).first
  end

  def author
    @author ||= User.find_by_email(author_email)
  end

  def committer
    @committer ||= User.find_by_email(committer_email)
  end

  def touch
    # do nothing
  end

  def method_missing(m, *args, &block)
    @raw.send(m, *args, &block)
  end

  def respond_to?(method, include_all = false)
    return true if @raw.respond_to?(method)
    super
  end

  def diff_refs
    Diff::DiffRefs.new(
      base_sha: self.parent_id || GitObject::BLANK_SHA,
      head_sha: self.sha
    )
  end

  def raw_diffs(*args)
    raw.diffs(*args)
  end

  def raw_deltas
    raw.deltas
  end

  def diffs(repo, diff_options = {})
    Diff::FileCollection::Commit.new(
      self,
      repo:,
      diff_options:
    )
  end

  def signature
    return @signature if defined?(@signature)

    @signature = @gpg_commit&.signature
  end
end
