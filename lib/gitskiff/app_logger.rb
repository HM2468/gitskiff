# frozen_string_literal: true

module Gitskiff
  class AppLogger < Gitskiff::Logger
    class << self
      def file_name
        'application.log'
      end

      # @param [Exception] exception
      def backtrace(exception, extra = {})
        first_caller = caller_locations(1..1).first
        position = first_caller

        exception_class = exception.class
        message = exception.try(:message)
        backtrace = exception.try(:backtrace).try(:join, "\n\tat ")
        log_info = ''
        extra.each do |k, v|
          log_info += "#{k}: #{v},"
        end
        log_info += "log at: #{position}\n#{exception_class}: #{message} \n\tat #{backtrace}"
        error(log_info)
      end
    end
  end
end
