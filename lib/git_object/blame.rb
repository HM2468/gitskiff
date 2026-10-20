# frozen_string_literal: true

module GitObject
  class Blame
    include Gitskiff::EncodingHelper

    attr_reader :lines, :blames, :range

    def initialize(repository, sha, path, range: nil)
      @repo = repository
      @sha = sha
      @path = path
      @range = range
      @lines = []
      @blames = load_blame
    end

    def each
      @blames.each do |blame|
        yield(blame.commit, blame.line)
      end
    end

    private

    def load_blame
      output = encode_utf8(@repo.gitaly_commit_client.raw_blame(@sha, @path, range:))

      process_raw_blame(output)
    end

    def process_raw_blame(output)
      final = []
      info, contents, commits = {}, {}, {}
      lineno = nil

      # Porcelain output: a "<sha> <orig_lineno> <final_lineno>" header per
      # line, then the content prefixed with a tab. Final line numbers are
      # absolute even when a range is given, so key the content by them.
      output.split("\n").each do |line|
        if line[0, 1] == "\t"
          contents[lineno] = line[1..] if lineno
        elsif (m = /^(\h{40}|\h{64}) (\d+) (\d+)/.match(line))
          commit_id, old_lineno, lineno = m[1], m[2].to_i, m[3].to_i
          commits[commit_id] = nil unless commits.key?(commit_id)
          info[lineno] = [ commit_id, old_lineno ]
        end
      end

      GitObject::Commit.batch_by_oid(@repo, commits.keys).each do |commit|
        commits[commit.sha] = commit
      end

      # get it together
      info.sort.each do |lineno, (commit_id, old_lineno)|
        commit = commits[commit_id]
        final << BlameLine.new(lineno, old_lineno, commit, contents[lineno])
      end

      @lines = final
    end
  end

  class BlameLine
    attr_accessor :lineno, :oldlineno, :commit, :line
    def initialize(lineno, oldlineno, commit, line)
      @lineno = lineno
      @oldlineno = oldlineno
      @commit = commit
      @line = line
    end
  end
end
