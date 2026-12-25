# frozen_string_literal: true

module GitalyClient
  class RepositoryService
    include Gitskiff::EncodingHelper

    def initialize(repository)
      @repository = repository
      @gitaly_repo = repository.gitaly_repository
      @storage = repository.storage
    end

    def exists?
      request = Gitaly::RepositoryExistsRequest.new(repository: @gitaly_repo)

      response = GitalyClient.call(@storage, :repository_service, :repository_exists, request, timeout: GitalyClient.fast_timeout)

      response.exists
    end

    def optimize_repository
      request = Gitaly::OptimizeRepositoryRequest.new(repository: @gitaly_repo)
      GitalyClient.call(@storage, :repository_service, :optimize_repository, request, timeout: GitalyClient.long_timeout)
    end

    def garbage_collect(create_bitmap, prune_expire:, return_op:)
      request = Gitaly::GarbageCollectRequest.new(repository: @gitaly_repo, create_bitmap:, prune_expire:)
      GitalyClient.call(@storage, :repository_service, :garbage_collect, request, timeout: GitalyClient.long_timeout) do |kwargs|
        kwargs[:return_op] = return_op
        kwargs
      end
    end

    def repository_size
      request = Gitaly::RepositorySizeRequest.new(repository: @gitaly_repo)
      response = GitalyClient.call(@storage, :repository_service, :repository_size, request, timeout: GitalyClient.medium_timeout)
      response.size
    end

    # rubocop: disable Metrics/ParameterLists
    # The "remote" parameter is going away soonish anyway, at which point the
    # Rubocop warning can be enabled again.
    def fetch_remote(url, refmaps:, ssh_auth:, forced:, no_tags:, timeout:, prune: false, check_refs_changed: false)
      request = Gitaly::FetchRemoteRequest.new(
        repository: @gitaly_repo, force: forced,
        no_tags:, timeout:, no_prune: !prune,
        check_refs_changed:
      )

      request.remote_params = Gitaly::Remote.new(url:, resolved_address: Gitskiff::UrlBlocker.resolved_address!(url), mirror_refmaps: Array.wrap(refmaps).map(&:to_s))

      if ssh_auth&.ssh_mirror_url?
        if ssh_auth.ssh_key_auth? && ssh_auth.ssh_private_key.present?
          request.ssh_key = ssh_auth.ssh_private_key
        end

        if ssh_auth.ssh_known_hosts.present?
          request.known_hosts = ssh_auth.ssh_known_hosts
        end
      end

      GitalyClient.call(@storage, :repository_service, :fetch_remote, request, timeout: GitalyClient.long_timeout)
    end
    # rubocop: enable Metrics/ParameterLists

    # rubocop: disable Metrics/ParameterLists
    def fetch_internal(source_repository, refmaps:, forced:, no_tags:, timeout:, prune: false, check_refs_changed: false)
      request = Gitaly::FetchInternalRequest.new(
        repository: @gitaly_repo,
        source_repository: source_repository.gitaly_repository,
        force: forced, no_tags:, timeout:, no_prune: !prune,
        check_refs_changed:,
        mirror_refmaps: Array.wrap(refmaps).map(&:to_s)
      )

      GitalyClient.call(
        @storage,
        :repository_service,
        :fetch_internal,
        request,
        remote_storage: source_repository.storage,
        timeout: GitalyClient.long_timeout
      )
    end
    # rubocop: enable Metrics/ParameterLists

    def create_repository(initial_branch)
      request = Gitaly::CreateRepositoryRequest.new(repository: @gitaly_repo, initial_branch:)
      GitalyClient.call(@storage, :repository_service, :create_repository, request, timeout: GitalyClient.fast_timeout)
    end

    def archive(commit_id, prefix, format, path, save_path)
      request = Gitaly::GetArchiveRequest.new(
        repository: @gitaly_repo,
        commit_id:,
        prefix:,
        format: archive_format(format),
        path:,
        elide_path: true)
      response = GitalyClient.call(@storage, :repository_service, :get_archive, request, timeout: GitalyClient.long_timeout)
      write_stream_to_file(response, save_path)
    end

    def has_local_branches?
      request = Gitaly::HasLocalBranchesRequest.new(repository: @gitaly_repo)
      response = GitalyClient.call(@storage, :repository_service, :has_local_branches, request, timeout: GitalyClient.medium_timeout)

      response.value
    end

    def find_merge_base(*revisions)
      request = Gitaly::FindMergeBaseRequest.new(
        repository: @gitaly_repo,
        revisions: revisions.map { |r| encode_binary(r) }
      )

      response = GitalyClient.call(@storage, :repository_service, :find_merge_base, request, timeout: GitalyClient.fast_timeout)
      response.base.presence
    end

    def fork_repository(source_repository)
      request = Gitaly::CreateForkRequest.new(
        repository: @gitaly_repo,
        source_repository: source_repository.gitaly_repository
      )

      GitalyClient.call(
        @storage,
        :repository_service,
        :create_fork,
        request,
        remote_storage: source_repository.storage,
        timeout: GitalyClient.long_timeout
      )
    end

    def import_repository(source, http_authorization_header: '', mirror: false)
      request = Gitaly::CreateRepositoryFromURLRequest.new(
        repository: @gitaly_repo,
        url: source,
        resolved_address: Gitskiff::UrlBlocker.resolved_address!(source),
        http_authorization_header:,
        mirror:
      )

      GitalyClient.call(
        @storage,
        :repository_service,
        :create_repository_from_url,
        request,
        timeout: GitalyClient.long_timeout
      )
    end

    def fetch_source_branch(source_repository, source_branch, local_ref, negotiation_tips: nil)
      request = Gitaly::FetchSourceBranchRequest.new(
        repository: @gitaly_repo,
        source_repository: source_repository.gitaly_repository,
        source_branch: source_branch.b,
        target_ref: local_ref.b,
        negotiation_tips:
      )

      response = GitalyClient.call(
        @storage,
        :repository_service,
        :fetch_source_branch,
        request,
        timeout: GitalyClient.long_timeout,
        remote_storage: source_repository.storage
      )

      response.result
    end

    def fsck
      request = Gitaly::FsckRequest.new(repository: @gitaly_repo)
      response = GitalyClient.call(@storage, :repository_service, :fsck, request, timeout: GitalyClient.long_timeout)

      if response.error.empty?
        [ '', 0 ]
      else
        [ response.error.b, 1 ]
      end
    end

    def create_bundle(save_path)
      gitaly_fetch_stream_to_file(
        save_path,
        :create_bundle,
        Gitaly::CreateBundleRequest,
        GitalyClient.long_timeout
      )
    end

    def write_ref(ref_path, ref, old_ref)
      request = Gitaly::WriteRefRequest.new(
        repository: @gitaly_repo,
        ref: ref_path.b,
        revision: ref.b
      )
      request.old_revision = old_ref.b unless old_ref.nil?

      GitalyClient.call(@storage, :repository_service, :write_ref, request, timeout: GitalyClient.default_timeout)
    end

    def set_full_path(path)
      GitalyClient.call(
        @storage,
        :repository_service,
        :set_full_path,
        Gitaly::SetFullPathRequest.new(
          repository: @gitaly_repo,
          path:
        ),
        timeout: GitalyClient.fast_timeout
      )

      nil
    end

    # Server-side backups (gitaly's [backup] config). A repository's backups
    # live under its own path: the vanity repository is the repository
    # itself. A large repository's full backup takes long, hence the maximum
    # timeout. Returns :skipped when the repository does not exist on its
    # storage (an empty repository is backed up like any other), else the
    # response.
    def backup(backup_id:, incremental:)
      request = Gitaly::BackupRepositoryRequest.new(repository: @gitaly_repo, vanity_repository: @gitaly_repo,
                                                    backup_id:, incremental:)
      GitalyClient.call(@storage, :repository_service, :backup_repository, request, timeout: GitalyClient.max_timeout)
    rescue GRPC::FailedPrecondition => e
      raise unless skipped_backup?(e)

      :skipped
    end

    # Restores this repository from the latest backup of vanity (default:
    # this repository); a backup ID restores that one. Returns :skipped when
    # there is no backup. On a skip gitaly removes this repository unless
    # always_create is set — keep it on for a repository that exists; with it
    # on, a missing backup of an existing repository is not reported (the
    # call succeeds without restoring anything).
    def restore_backup(vanity: @gitaly_repo, backup_id: '', always_create: true)
      request = Gitaly::RestoreRepositoryRequest.new(repository: @gitaly_repo, vanity_repository: vanity,
                                                     backup_id:, always_create:)
      GitalyClient.call(@storage, :repository_service, :restore_repository, request, timeout: GitalyClient.max_timeout)
    rescue GRPC::FailedPrecondition => e
      raise unless skipped_backup?(e)

      :skipped
    end

    # Keeps the backup chain of the full backup keep_backup_id, which must be
    # the latest backup, and deletes every other backup of the repository
    def prune_backups(keep_backup_id:)
      request = Gitaly::PruneRepositoryBackupsRequest.new(repository: @gitaly_repo, vanity_repository: @gitaly_repo,
                                                          keep_backup_id:)
      GitalyClient.call(@storage, :repository_service, :prune_repository_backups, request,
                        timeout: GitalyClient.max_timeout)
    end

    # Deletes every backup of the repository, which need not exist any more
    def delete_all_backups
      request = Gitaly::PruneRepositoryBackupsRequest.new(repository: @gitaly_repo, vanity_repository: @gitaly_repo,
                                                          delete_all: true)
      GitalyClient.call(@storage, :repository_service, :prune_repository_backups, request,
                        timeout: GitalyClient.max_timeout)
    end

    def calculate_checksum
      request  = Gitaly::CalculateChecksumRequest.new(repository: @gitaly_repo)
      response = GitalyClient.call(@storage, :repository_service, :calculate_checksum, request, timeout: GitalyClient.fast_timeout)
      response.checksum.presence
    rescue GRPC::DataLoss => e
      raise GitObject::Repository::InvalidRepository, e
    end

    def raw_changes_between(from, to)
      request = Gitaly::GetRawChangesRequest.new(repository: @gitaly_repo, from_revision: from, to_revision: to)

      GitalyClient.call(@storage, :repository_service, :get_raw_changes, request, timeout: GitalyClient.fast_timeout)
    end

    def search_files_by_name(ref, query)
      request = Gitaly::SearchFilesByNameRequest.new(repository: @gitaly_repo, ref:, query:)
      GitalyClient.call(@storage, :repository_service, :search_files_by_name, request, timeout: GitalyClient.fast_timeout).flat_map(&:files)
    end

    def search_files_by_content(ref, query, options = {})
      request = Gitaly::SearchFilesByContentRequest.new(repository: @gitaly_repo, ref:, query:)
      response = GitalyClient.call(@storage, :repository_service, :search_files_by_content, request, timeout: GitalyClient.default_timeout)
      search_results_from_response(response, options)
    end

    def search_files_by_regexp(ref, filter)
      request = Gitaly::SearchFilesByNameRequest.new(repository: @gitaly_repo, ref:, query: '.', filter:)
      GitalyClient.call(@storage, :repository_service, :search_files_by_name, request, timeout: GitalyClient.fast_timeout).flat_map(&:files)
    end

    def rename(relative_path)
      request = Gitaly::RenameRepositoryRequest.new(repository: @gitaly_repo, relative_path:)

      GitalyClient.call(@storage, :repository_service, :rename_repository, request, timeout: GitalyClient.fast_timeout)
    end

    def remove
      request = Gitaly::RemoveRepositoryRequest.new(repository: @gitaly_repo)

      GitalyClient.call(@storage, :repository_service, :remove_repository, request, timeout: GitalyClient.long_timeout)
    end

    private

    # The SkippedError detail of BackupRepository / RestoreRepository: no
    # repository to back up, or no backup to restore
    def skipped_backup?(error)
      Array(error.to_rpc_status&.details).any? { |detail| detail.type_url.end_with?('.SkippedError') }
    end

    def search_results_from_response(gitaly_response, options = {})
      limit = options[:limit]

      matches = []
      matches_count = 0
      current_match = +''

      gitaly_response.each do |message|
        next if message.nil?

        break if limit && matches_count >= limit

        current_match << message.match_data

        if message.end_of_match
          matches << current_match
          current_match = +''
          matches_count += 1
        end
      end

      matches
    end

    def gitaly_fetch_stream_to_file(save_path, rpc_name, request_class, timeout)
      request = request_class.new(repository: @gitaly_repo)
      response = GitalyClient.call(
        @storage,
        :repository_service,
        rpc_name,
        request,
        timeout:
      )
      write_stream_to_file(response, save_path)
    end

    def write_stream_to_file(response, save_path)
      File.open(save_path, 'wb') do |f|
        response.each do |message|
          f.write(message.data)
        end
      end
      # If the file is empty means that we received an empty stream, we delete the file
      FileUtils.rm(save_path) if File.zero?(save_path)
    end

    def archive_format(format)
      case format
      when 'tar'
        Gitaly::GetArchiveRequest::Format::TAR
      when 'zip'
        Gitaly::GetArchiveRequest::Format::ZIP
      when 'tar.bz2'
        Gitaly::GetArchiveRequest::Format::TAR_BZ2
      when 'tar.gz'
        Gitaly::GetArchiveRequest::Format::TAR_GZ
      end
    end
  end
end
