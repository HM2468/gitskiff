# frozen_string_literal: true

module Repos
  module PullRequests
    module DiffPosition
      # Marks a diff position (inline comment thread) as resolved or unresolved.
      #
      # Usage:
      #   Repos::PullRequests::DiffPosition::ResolveService.new(
      #     diff_position, resolved: true, current_user: user
      #   ).call
      class ResolveService
        def initialize(diff_position, resolved:, current_user:)
          @diff_position = diff_position
          @resolved      = resolved
          @current_user  = current_user
        end

        def call
          @resolved ? resolve! : unresolve!
        end

        private

        def resolve!
          @diff_position.update!(
            resolved_state: true,
            resolved_at:    Time.current,
            resolved_user:  @current_user
          )
        end

        def unresolve!
          @diff_position.update!(
            resolved_state: false,
            resolved_at:    nil,
            resolved_user:  nil
          )
        end
      end
    end
  end
end
