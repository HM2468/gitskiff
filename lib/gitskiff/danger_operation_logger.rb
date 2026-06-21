# frozen_string_literal: true

module Gitskiff
  class DangerOperationLogger < Gitskiff::Logger
    def self.file_name
      'danger_operation.log'
    end
  end
end
