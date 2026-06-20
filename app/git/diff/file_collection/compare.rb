# frozen_string_literal: true

module Diff
  module FileCollection
    class Compare < Base
      def initialize(compare, repo:, diff_options:)
        super(compare,
          repo:,
          diff_options:,
          diff_refs: compare.diff_refs)
      end
    end
  end
end
