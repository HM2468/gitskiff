# frozen_string_literal: true

module Diff
  module FileCollection
    class Commit < Base
      def initialize(commit, repo:, diff_options:)
        super(
          commit,
          repo:,
          diff_options:,
          diff_refs: commit.diff_refs
        )
      end
    end
  end
end
