# frozen_string_literal: true

# Keeps "<done> <failed> <total>" in INTEGRATION_PROGRESS_FILE, which
# bin/integration-run sets per lane and polls for its progress lines.
# Without the variable (a plain bin/rails test) nothing is written.
module ProgressReporter
  def self.minitest_plugin_init(options)
    path = ENV['INTEGRATION_PROGRESS_FILE']
    Minitest.reporter << Reporter.new(path, options) if path.present?
  end

  class Reporter < Minitest::AbstractReporter
    def initialize(path, options)
      super()
      @path = path
      @options = options
      @done = 0
      @failed = 0
    end

    def start
      @total = Minitest::Runnable.runnables.sum { |suite| suite.filter_runnable_methods(@options).size }
      write
    end

    def record(result)
      @done += 1
      @failed += 1 unless result.passed? || result.skipped?
      write
    end

    private

    # Written whole and renamed, so the reader never sees a partial line
    def write
      File.write("#{@path}.tmp", "#{@done} #{@failed} #{@total}\n")
      File.rename("#{@path}.tmp", @path)
    end
  end
end

Minitest.register_plugin(ProgressReporter)
