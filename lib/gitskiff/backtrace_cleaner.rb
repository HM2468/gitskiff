# frozen_string_literal: true

module Gitskiff
  module BacktraceCleaner
    IGNORE_BACKTRACES = %w[
      config/initializers
      lib/gitskiff/middleware/
      lib/gitskiff/sidekiq_middleware/
    ].freeze

    IGNORED_BACKTRACES_REGEXP = Regexp.union(IGNORE_BACKTRACES).freeze

    def self.clean_backtrace(backtrace)
      return unless backtrace

      Array(Rails.backtrace_cleaner.clean(backtrace)).reject do |line|
        line.match(IGNORED_BACKTRACES_REGEXP)
      end
    end
  end
end
