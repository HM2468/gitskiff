# frozen_string_literal: true

# Writes the location (test/x_test.rb:LINE) of every failed or errored case
# to INTEGRATION_FAILED_FILE, which bin/integration-run sets per lane, so
# `bin/integration-test --failed` reruns exactly those cases. Without the
# variable (a plain bin/rails test) nothing is recorded.
module FailedCasesReporter
  def self.minitest_plugin_init(_options)
    path = ENV['INTEGRATION_FAILED_FILE']
    Minitest.reporter << Reporter.new(path) if path.present?
  end

  class Reporter < Minitest::AbstractReporter
    def initialize(path)
      super()
      @path = path
      @locations = []
    end

    def record(result)
      return if result.passed? || result.skipped?

      file, line = result.source_location
      @locations << "#{file.delete_prefix("#{Rails.root}/")}:#{line}"
    end

    def report
      File.write(@path, @locations.uniq.map { |location| "#{location}\n" }.join)
    end
  end
end

Minitest.register_plugin(FailedCasesReporter)
