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

    def self.backtrace(exception, extra = {})
      first_caller = caller_locations(1..1).first

      exception_class = exception.class
      message = exception.try(:message)
      backtrace = exception.try(:backtrace).try(:join, "\n\tat ")
      log_info = extra.map { |k, v| "#{k}: #{v}," }.join
      log_info += "log at: #{first_caller}\n#{exception_class}: #{message} \n\tat #{backtrace}"
      error(log_info)
    end

    def self.read_latest
      path = Rails.root.join('log', file_name)
      self.build unless File.exist?(path)
      `tail -n 2000 #{path}`.split("\n")
    end

    def self.read_latest_for(filename)
      path = Rails.root.join('log', filename)
      `tail -n 2000 #{path}`.split("\n")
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
