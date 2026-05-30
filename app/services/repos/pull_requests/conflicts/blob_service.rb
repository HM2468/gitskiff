# frozen_string_literal: true

module PullRequests
  module Conflicts
    class BlobService < ::PullRequests::Conflicts::BaseService
      include ::MarkupHelper

      def call
        super

        file_path = CGI.unescape(options[:path]) rescue options[:path]
        conflict = conflicts.file_for_path(file_path, file_path)
        return {} unless conflict

        conflict.as_json(full_content: true)
      end

      private

      def blob_entry(blob)
        {
          oid:    blob.oid,
          path:   blob.path,
          data:   blob_data(blob),
          size:   blob.size,
          type:   blob_type(blob),
          binary: blob.binary?
        }
      end

      def blob_type(blob)
        if blob.image?
          'image'
        elsif blob.text?
          gitskiff_markup?(blob.name) ? 'markdown' : 'code'
        else
          'binary'
        end
      end

      def blob_data(blob)
        if blob.image?
          "data:#{blob.mime_type};base64,#{Base64.encode64(blob.data)}"
        elsif blob.text?
          blob.data
        else
          blob.binary? ? 'Unable to retrieve binary file' : blob.data
        end
      end
    end
  end
end
