# frozen_string_literal: true

module PullRequests
  module Conflicts
    class ListService < ::PullRequests::Conflicts::BaseService
      def call
        super

        conflicts_list = conflicts.files.map do |file|
          {
            status: 'conflict',
            status_char: 'C',
            binary: file.content.blank?,
            ours: {
              path: encode!(file.our_path)
            },
            theirs: {
              path: encode!(file.their_path)
            }
          }
        end

        pull_request.as_json.merge(
          source_branch_sha: diff_refs.head_sha,
          target_branch_sha: diff_refs.start_sha,
          conflicts: conflicts_list
        )
      end
    end
  end
end
