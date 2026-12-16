# frozen_string_literal: true

module Lfsd
  # Lfsd::Client#finalize was refused: links without a repository id remain.
  class LegacyLinksRemain < StandardError
    attr_reader :remaining

    def initialize(remaining)
      @remaining = remaining
      super("#{remaining} link(s) without a repository id remain")
    end
  end
end
