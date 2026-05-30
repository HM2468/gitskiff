# frozen_string_literal: true

module Repos
  module PullRequests
    module Conflicts
      # Returns the raw content of a single conflicted file for the in-browser editor.
      #
      # Usage:
      #   svc    = Repos::PullRequests::Conflicts::BlobService.new(user, pr, path: 'src/foo.rb')
      #   result = svc.call
      #   result # => conflict file JSON hash or {}
      class BlobService < Service::Base
        include ::MarkupHelper

        def call
          super
          path     = CGI.unescape(options[:path]) rescue options[:path]
          conflict = conflicts.file_for_path(path, path)
          return {} unless conflict

          conflict.as_json(full_content: true)
        end
      end
    end
  end
end
