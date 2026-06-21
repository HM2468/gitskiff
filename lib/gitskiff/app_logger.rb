# frozen_string_literal: true

module Gitskiff
  class AppLogger < Gitskiff::Logger
    def self.file_name
      'application.log'
    end
  end
end
