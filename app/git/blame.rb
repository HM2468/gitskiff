# frozen_string_literal: true

# Blame of one file at a commit, as consecutive line groups that share the
# commit that last changed them.
class Blame
  attr_accessor :blob, :commit

  def initialize(repository, commit, blob)
    @repository = repository
    @commit = commit
    @blob = blob
    @commits = {}
  end

  # [{ commit:, start_line:, lines: [...] }] — lines are highlighted HTML when
  # highlight is true, the raw text otherwise
  def groups(highlight: true)
    groups = []
    current_group = nil

    blame.lines.each do |blame_line|
      commit = commit_for(blame_line.commit)
      if current_group.nil? || current_group[:commit].id != commit.id
        current_group = { commit:, start_line: blame_line.lineno, lines: [] }
        groups << current_group
      end

      line = highlight ? highlighted_lines[blame_line.lineno - 1].to_s.html_safe : blame_line.line.to_s
      current_group[:lines] << line
    end

    groups
  end

  # Distinct commits of the blame, in first-appearance order
  def commits
    blame.lines.each { |blame_line| commit_for(blame_line.commit) }
    @commits.values
  end

  private

  def blame
    @blame ||= GitObject::Blame.new(@repository.raw_repository, @commit.id, @blob.path)
  end

  # One Commit wrapper per sha, so author lookups are memoized across groups
  def commit_for(raw_commit)
    @commits[raw_commit.sha] ||= Commit.new(raw_commit, @repository.repo)
  end

  def highlighted_lines
    @highlighted_lines ||= Gitskiff::Highlight.highlight(@blob.name, @blob.data, line_numbers: false).split("\n", -1)
  end
end
