# frozen_string_literal: true

module GitalyClient
  class PraefectInfoService
    def initialize(repository)
      @repository = repository
      @gitaly_repo = repository.gitaly_repository
      @storage = repository.storage
    end

    def replicas
      request = Gitaly::RepositoryReplicasRequest.new(repository: @gitaly_repo)

      GitalyClient.call(@storage, :praefect_info_service, :repository_replicas, request, timeout: GitalyClient.fast_timeout)
    end

    def metadata
      request = Gitaly::GetRepositoryMetadataRequest.new(
        path: {
          virtual_storage: @storage,
          relative_path: @gitaly_repo.relative_path
        }
      )

      GitalyClient.call(@storage, :praefect_info_service, :get_repository_metadata, request, timeout: GitalyClient.fast_timeout)
    end
  end
end
