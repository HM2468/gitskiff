# frozen_string_literal: true

module Gitskiff
  module Routes
    extend self

    # @see https://github.com/rails/rails/pull/37927
    # @see https://github.com/ruby/ruby/pull/2752
    def url_helpers
      @url_helpers ||= Rails.application.routes.url_helpers
    end
  end
end
