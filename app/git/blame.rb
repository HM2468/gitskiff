# frozen_string_literal: true

class Blame
  attr_accessor :blob, :commit

  def initialize(repository, commit, blob)
    @repository = repository
    @commit = commit
    @blob = blob
  end

  def groups(highlight: true)
    prev_sha = nil
    groups = []
    current_group = nil

    i = 0
    blame.each do |commit, line|
      commit = Commit.new(commit)

      sha = commit.sha
      if prev_sha != sha
        groups << current_group if current_group
        current_group = { commit:, lines: [] }
      end

      line = highlighted_lines[i].to_s.html_safe if highlight
      current_group[:lines] << line

      prev_sha = sha
      i += 1
    end
    groups << current_group if current_group

    groups
  end

  private

  def blame
    @blame ||= GitObject::Blame.new(@repository.raw_repository, @commit.id, @blob.path)
  end

  def highlighted_lines
    @highlighted_lines ||= Gitskiff::Highlight.highlight(@blob.name, @blob.data, line_numbers: false).split("\n", -1)
  end
end
