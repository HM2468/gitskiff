# frozen_string_literal: true

module Diff
  module FileCollection
    class PullRequest < Base
      def initialize(pull_request, diff_options:)
        super(
          pull_request,
          repo: pull_request.repo,
          diff_options:,
          diff_refs: pull_request.diff_refs
        )
      end
    end
  end
end
