# frozen_string_literal: true

module Gitskiff
  class RequestContext
    include Singleton

    attr_accessor :request_id

    class << self
      def instance
        Gitskiff::SafeRequestStore[:request_context] ||= new
      end
    end
  end
end
