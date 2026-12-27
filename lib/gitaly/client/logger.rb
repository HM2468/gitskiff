# frozen_string_literal: true

module Gitaly
  module Client
    class Logger < Gitskiff::Logger
      def self.file_name
        'githost.log'
      end

      def format_message(severity, timestamp, progname, msg)
        "#{timestamp.to_fs(:long)} -> #{severity} -> #{msg}\n"
      end
    end
  end
end
