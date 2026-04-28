# frozen_string_literal: true

module Gitskiff
  class PoliciesLogger < Gitskiff::Logger
    def self.file_name
      'policies.log'
    end

    def format_message(severity, timestamp, progname, msg)
      "#{timestamp.strftime('%B %d, %Y %H:%M')}: #{msg}\n"
    end
  end
end
