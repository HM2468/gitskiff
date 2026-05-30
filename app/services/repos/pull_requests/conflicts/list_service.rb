# frozen_string_literal: true

module Repos
  module PullRequests
    module Conflicts
      # Returns the list of conflicted files and branch SHAs for the conflict editor.
      #
      # Usage:
      #   result = Repos::PullRequests::Conflicts::ListService.new(user, pr).call
      class ListService < Service::Base
        def call
          super

          conflict_list = conflicts.files.map do |file|
            {
              status:      'conflict',
              status_char: 'C',
              binary:      file.content.blank?,
              ours:   { path: encode!(file.our_path) },
              theirs: { path: encode!(file.their_path) }
            }
          end

          pull_request.as_json.merge(
            source_branch_sha: diff_refs.head_sha,
            target_branch_sha: diff_refs.start_sha,
            conflicts:         conflict_list
          )
        end
      end
    end
  end
end
