# frozen_string_literal: true

module Gitaly
  module Client
    class BlobService
      include Gitskiff::EncodingHelper

      def initialize(repository)
        @gitaly_repo = repository.gitaly_repository
      end

      def get_blob(oid:, limit:)
        request = Gitaly::GetBlobRequest.new(
          repository: @gitaly_repo,
          oid:,
          limit:
        )
        response = Gitaly::Client.call(@gitaly_repo.storage_name, :blob_service, :get_blob, request, timeout: Gitaly::Client.fast_timeout)
        consume_blob_response(response)
      end

      def list_blobs(revisions, limit: 0, bytes_limit: 0, with_paths: false, dynamic_timeout: nil)
        request = Gitaly::ListBlobsRequest.new(
          repository: @gitaly_repo,
          revisions: Array.wrap(revisions),
          limit:,
          bytes_limit:,
          with_paths:
        )

        timeout =
          if dynamic_timeout
            [ dynamic_timeout, Gitaly::Client.medium_timeout ].min
          else
            Gitaly::Client.medium_timeout
          end

        response = Gitaly::Client.call(@gitaly_repo.storage_name, :blob_service, :list_blobs, request, timeout:)
        Gitaly::Client::BlobsStitcher.new(Gitaly::Client::ListBlobsAdapter.new(response))
      end

      def batch_lfs_pointers(blob_ids)
        return [] if blob_ids.empty?

        request = Gitaly::GetLFSPointersRequest.new(
          repository: @gitaly_repo,
          blob_ids:
        )

        response = Gitaly::Client.call(@gitaly_repo.storage_name, :blob_service, :get_lfs_pointers, request, timeout: Gitaly::Client.medium_timeout)
        map_lfs_pointers(response)
      end

      def get_blobs(revision_paths, limit = -1)
        return [] if revision_paths.empty?

        request_revision_paths = revision_paths.map do |rev, path|
          Gitaly::GetBlobsRequest::RevisionPath.new(revision: rev, path: encode_binary(path))
        end

        request = Gitaly::GetBlobsRequest.new(
          repository: @gitaly_repo,
          revision_paths: request_revision_paths,
          limit:
        )

        response = Gitaly::Client.call(
          @gitaly_repo.storage_name,
          :blob_service,
          :get_blobs,
          request,
          timeout: Gitaly::Client.fast_timeout)

        Gitaly::Client::BlobsStitcher.new(response)
      end

      # The LFS pointers a push introduces: everything in the quarantine while
      # there is one, else what revisions reach and no ref does yet.
      def new_lfs_pointers(revisions, timeout:)
        request, rpc = create_new_lfs_pointers_request(revisions)
        response = Gitaly::Client.call(@gitaly_repo.storage_name, :blob_service, rpc, request, timeout:)
        map_lfs_pointers(response)
      end

      private

      def create_new_lfs_pointers_request(revisions)
        # If the check happens for a change which is using a quarantine
        # environment for incoming objects, then we can avoid doing the
        # necessary graph walk to detect only new LFS pointers and instead scan
        # through all quarantined objects.
        git_env = ::GitObject::HookEnv.all(@gitaly_repo.gl_repository)
        if git_env['GIT_OBJECT_DIRECTORY_RELATIVE'].present?
          repository = @gitaly_repo.dup
          repository.git_alternate_object_directories = Google::Protobuf::RepeatedField.new(:string)

          request = Gitaly::ListAllLFSPointersRequest.new(repository:)

          [ request, :list_all_lfs_pointers ]
        else
          request = Gitaly::ListLFSPointersRequest.new(
            repository: @gitaly_repo,
            revisions: (Array.wrap(revisions) + %w[--not --all]).map { |rev| encode_binary(rev) }
          )

          [ request, :list_lfs_pointers ]
        end
      end

      def consume_blob_response(response)
        data = []
        blob = nil
        response.each do |msg|
          if blob.nil?
            blob = msg
          end

          data << msg.data
        end

        return if blob.oid.blank?

        data = data.join

        GitObject::Blob.new(
          id: blob.oid,
          size: blob.size,
          data:,
          binary: GitObject::Blob.binary?(data)
        )
      end

      def map_lfs_pointers(response)
        response.flat_map do |message|
          message.lfs_pointers.map do |lfs_pointer|
            GitObject::Blob.new(
              id: lfs_pointer.oid,
              size: lfs_pointer.size,
              data: lfs_pointer.data,
              binary: GitObject::Blob.binary?(lfs_pointer.data)
            )
          end
        end
      end
    end
  end
end
