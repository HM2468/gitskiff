# frozen_string_literal: true

module GitObject
  module Conflict
    class File
      UnsupportedEncoding = Class.new(StandardError)
      UnresolvableError   = Class.new(StandardError)
      UnmergeableFile     = Class.new(UnresolvableError)

      attr_reader :their_path, :our_path, :our_mode, :repository, :commit_oid

      attr_accessor :raw_content

      def initialize(repository, commit_oid, conflict, raw_content)
        @repository = repository
        @commit_oid = commit_oid
        @their_path = conflict[:theirs][:path]
        @our_path = conflict[:ours][:path]
        @our_mode = conflict[:ours][:mode]
        @raw_content = raw_content
      end

      def content
        raise UnmergeableFile if @raw_content.blank? # Typically a binary file

        @content ||= @raw_content.dup.force_encoding('UTF-8')

        raise UnsupportedEncoding unless @content.valid_encoding?

        @content
      end

      def our_blob
        # REFACTOR NOTE: the source of "commit_oid" used to be
        # `merge_request.diff_refs.head_sha`. Instead of passing this value
        # around the new lib structure, I decided to use `@commit_oid` which is
        # That is what `merge_request.diff_refs.head_sha` is equivalent to when
        # "merge_request" is not persisted (see `MergeRequest#diff_head_commit`).
        # I think using the same oid is more consistent anyways, but if Conflicts
        # start breaking, the change described above is a good place to look at.
        @our_blob ||= repository.blob_at(@commit_oid, our_path)
      end

      def resolve_content(resolution)
        if resolution == content
          raise GitObject::Conflict::Resolver::ResolutionError, "Resolved content has no changes for file #{our_path}"
        end

        resolution
      end
    end
  end
end
