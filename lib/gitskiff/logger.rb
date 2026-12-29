# frozen_string_literal: true

module Gitskiff
  class Logger < ::Logger
    def self.error(message)
      build.error(message)
    end

    def self.info(message)
      build.info(message)
    end

    def self.warn(message)
      build.warn(message)
    end

    def self.debug(message)
      build.debug(message)
    end

    def self.build
      Gitskiff::SafeRequestStore[self.cache_key] ||= new(self.full_log_path)
    end

    def self.full_log_path
      Rails.root.join('log', file_name)
    end

    def self.cache_key
      'logger:' + self.full_log_path.to_s
    end

    def format_message(severity, timestamp, progname, msg)
      "#{timestamp.strftime('%B %d, %Y %H:%M:%S')}: #{msg}\n"
    end
  end
end
