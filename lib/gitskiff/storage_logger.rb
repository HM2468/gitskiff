# frozen_string_literal: true

module Gitskiff
  class StorageLogger < Gitskiff::AppLogger
    def self.file_name
      'storage.log'
    end

    def self.error(hash)
      super(hash.to_json)
    end

    def self.info(hash)
      super(hash.to_json)
    end
  end
end
