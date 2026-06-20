# frozen_string_literal: true

module GitObject
  module Conflict
    class Resolver
      include GitObject::WrapsGitalyErrors

      ConflictSideMissing = Class.new(StandardError)
      ResolutionError = Class.new(StandardError)

      def initialize(target_repository, our_commit_oid, their_commit_oid, our_label:, their_label:, allow_tree_conflicts: false)
        @target_repository = target_repository
        @our_commit_oid = our_commit_oid
        @their_commit_oid = their_commit_oid
        @our_label = our_label
        @their_label = their_label
        @allow_tree_conflicts = allow_tree_conflicts
      end

      def conflicts
        @conflicts ||= wrapped_gitaly_errors do
          gitaly_conflicts_client(@target_repository).list_conflict_files(allow_tree_conflicts: @allow_tree_conflicts).to_a
        end
      rescue GRPC::FailedPrecondition => e
        raise GitObject::Conflict::Resolver::ConflictSideMissing.new(e.message)
      rescue GRPC::BadStatus => e
        raise GitObject::CommandError.new(e)
      end

      def resolve_conflicts(source_repository, resolution, source_branch:, target_branch:)
        wrapped_gitaly_errors do
          gitaly_conflicts_client(source_repository).resolve_conflicts(@target_repository, resolution, source_branch, target_branch)
        end
      end

      def conflict_for_path(conflicts, old_path, new_path)
        conflicts.find do |conflict|
          conflict.their_path == old_path && conflict.our_path == new_path
        end
      end

      private

      def gitaly_conflicts_client(repository)
        repository.gitaly_conflicts_client(@our_commit_oid, @their_commit_oid, our_label: @our_label, their_label: @their_label)
      end
    end
  end
end
