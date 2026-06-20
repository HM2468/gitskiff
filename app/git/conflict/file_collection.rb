# frozen_string_literal: true

module Conflict
  class FileCollection
    attr_reader :pull_request

    def initialize(pull_request, allow_tree_conflicts: false)
      @target_repo = pull_request.target_repo.repository.raw_repository
      @source_repo = pull_request.source_repo.repository.raw_repository
      @our_commit_id = pull_request.diff_refs.head_sha
      @their_commit_id = pull_request.diff_refs.start_sha
      @pull_request = pull_request
      @allow_tree_conflicts = allow_tree_conflicts
    end

    def resolver
      @resolver ||= GitObject::Conflict::Resolver.new(
        @target_repo, @our_commit_id, @their_commit_id,
        our_label: pull_request.source_branch,
        their_label: pull_request.target_branch,
        allow_tree_conflicts: @allow_tree_conflicts
      )
    end

    def resolve(user, commit_message, files)
      resolution = GitObject::Conflict::Resolution.new(user, files, commit_message)
      args = {
        source_branch: pull_request.source_branch,
        target_branch: pull_request.target_branch
      }
      resolver.resolve_conflicts(@source_repo, resolution, args)
    end

    def files
      @files ||= resolver.conflicts.map do |conflict_file|
        Conflict::File.new(conflict_file)
      end
    end

    def can_be_resolved_in_ui?
      # Try to parse each conflict. If the PR's mergeable status hasn't been
      # updated, ensure that we don't say there are conflicts to resolve
      # when there are no conflict files.
      files.each(&:content)
      files.any?
    rescue GitObject::CommandError,
           GitObject::Conflict::Resolver::ConflictSideMissing,
           GitObject::Conflict::File::UnresolvableError,
           GitObject::Conflict::File::UnsupportedEncoding
      false
    end

    def file_for_path(old_path, new_path)
      files.find do |file|
        Gitskiff::EncodingHelper.encode!(file.their_path) == old_path && Gitskiff::EncodingHelper.encode!(file.our_path) == new_path
      end
    end
  end
end
