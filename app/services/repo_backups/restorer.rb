# frozen_string_literal: true

module RepoBackups
  # Restores one repository from its latest backup, under its lock, and brings
  # what Rails derives from the refs back in step: a restore writes them
  # directly, so no push event follows it.
  class Restorer
    def initialize(repo, lock:, user: nil, client: nil)
      @repo = repo
      @lock = lock
      @user = user
      @client = client
    end

    # :restored, or :skipped when there is no backup
    def call
      @lock.renew!
      raw = @repo.repository.raw_repository
      client = @client || Gitaly::Client::RepositoryService.new(raw)
      # A skipped restore (no backup) removes the repository it was called for
      # unless always_create is set: an existing repository keeps it and is
      # never touched; a missing one (after a disaster) goes without it, so the
      # missing backup is reported instead of "restored". The storage is asked
      # directly: a cached exists? may predate a lost storage
      return :skipped if client.restore_backup(always_create: raw.exists?) == :skipped

      refresh
      :restored
    end

    private

    def refresh
      @repo.reload_repository
      repository = @repo.repository
      repository.expire_exists_cache
      repository.expire_default_branch_cache
      repository.expire_tags_cache
      repository.expire_branches_cache
      return if @repo.empty_repo?

      @repo.discover_default_branch
      sync_branches
    end

    # Brings the branch table to the restored refs. Only rows whose head moved
    # are written, so the others keep their remark and creator (which
    # Repos::Branches::SyncService would reset)
    def sync_branches
      Branch.with_sync_lock(@repo.id) do
        rows = @repo.branches.without_deleted.pluck(:name, :commit_sha).to_h
        Branch.clean_invalid_branches(@repo).each do |branch|
          sha = branch.dereferenced_target.id
          next if rows[branch.name] == sha || branch.name.bytesize > GitObject::Branch::NAME_MAX_LENGTH

          Branch.modify!(@repo, branch.name, sha, @user&.id)
        end
      end
    end
  end
end
