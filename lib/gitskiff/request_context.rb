# frozen_string_literal: true

module Gitskiff
  class RequestContext
    include Singleton

    RequestDeadlineExceeded = Class.new(StandardError)

    attr_accessor :client_ip, :start_thread_cpu_time, :request_start_time, :request_id

    class << self
      def instance
        Gitskiff::SafeRequestStore[:request_context] ||= new
      end
    end

    def request_deadline
      return @request_deadline if defined?(@request_deadline)
      return @request_deadline = nil unless request_start_time

      @request_deadline = request_start_time + max_request_duration_seconds
    end

    def ensure_deadline_not_exceeded!
      return unless enabled?
      return unless request_deadline
      raise RequestDeadlineExceeded,
            "Request takes longer than #{max_request_duration_seconds} seconds"
    end

    private

    def max_request_duration_seconds
      Settings.gitskiff.max_request_duration_seconds
    end

    def enabled?
      !Rails.env.test?
    end
  end
end
