# frozen_string_literal: true

module Gitskiff
  class DangerOperationLogger < Gitskiff::Logger
    def self.file_name
      'danger_operation.log'
    end

    def format_message(severity, timestamp, progname, msg)
      "#{timestamp.to_s(:long)}: #{msg}\n"
    end
  end
end
