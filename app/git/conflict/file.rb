# frozen_string_literal: true

module Conflict
  class File
    # 'raw' holds the GitObject::Conflict::File that this instance wraps
    attr_reader :raw

    delegate :type, :content, :their_path, :our_path, :our_mode, :our_blob, :repository, to: :raw

    def initialize(raw)
      @raw = raw
    end

    def as_json(opts = {})
      json_hash = {
        ours: {
          path: our_path,
          mode: our_mode
        },
        theirs: {
          path: their_path
        }
      }

      json_hash.tap do |json_hash|
        if opts[:full_content]
          json_hash[:conflicts] = {
            path: our_path,
            data: content
          }
          json_hash[:ours][:data] = our_blob.data
        end
      end
    end
  end
end
