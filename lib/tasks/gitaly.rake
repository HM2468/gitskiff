# frozen_string_literal: true

require 'open3'

# One-off cleanup shipped with the attr.tree = HEAD switch: Gitaly no longer
# writes, reads or replicates $GIT_DIR/info/attributes (the ApplyGitattributes
# and GetInfoAttributes RPCs are gone), and its housekeeping deletes the file
# on the next repository optimization. This task removes it from every
# repository on every configured storage right away, so attribute handling
# flips to HEAD:.gitattributes immediately instead of waiting for
# housekeeping.
#
# Only storages whose path is a local directory of the Rails process are
# scanned (dev machines and co-located deployments); remote storages are left
# to Gitaly's own housekeeping. Idempotent — repositories without the file
# are skipped.
namespace :gitaly do
  desc 'Remove legacy info/attributes from all repositories on the local storages'
  task remove_info_attributes: :environment do
    removed = 0
    roots = []

    # Test env addresses storages by name with their local paths; dev and prod
    # use the single gitskiff.repos_path.
    storages = Gitskiff.config.repositories&.storages
    roots.concat(storages.values.filter_map { |storage| storage['path'].presence }) if storages
    roots << Gitskiff.config.gitskiff.repos_path if Gitskiff.config.gitskiff.repos_path.present?

    roots.uniq.each do |path|
      root = Pathname.new(path)
      puts "scanning #{root}"
      next unless root.directory?

      # Repository relative paths end in .git (repos/<h>/<h>/<sha>.git).
      Dir.glob('**/*.git/info/attributes', base: root).each do |relative|
        file = root.join(relative)
        File.delete(file)
        removed += 1
        puts "removed #{file}"
      rescue Errno::ENOENT
        nil # deleted concurrently — nothing left to do
      end
    end

    puts "done: #{removed} info/attributes file(s) removed"
  end

  # One-off cleanup shipped with the SetConfig / DeleteConfig removal: Rails
  # no longer writes receive.denyNonFastForwards into repository gitconfigs —
  # the gates send the value as a per-push command-line config, which always
  # overrides whatever the gitconfig holds. Leftover values are inert, but
  # this task clears them so the on-disk config stops lying about the
  # effective guard.
  #
  # Same locality rules as remove_info_attributes; git itself performs the
  # edit (git config --unset-all), because no Gitaly RPC writes config
  # anymore. Idempotent — repositories without the key are skipped.
  desc 'Unset receive.denyNonFastForwards from all repositories on the local storages'
  task unset_deny_non_fast_forwards: :environment do
    unset = 0
    roots = []

    storages = Gitskiff.config.repositories&.storages
    roots.concat(storages.values.filter_map { |storage| storage['path'].presence }) if storages
    roots << Gitskiff.config.gitskiff.repos_path if Gitskiff.config.gitskiff.repos_path.present?

    roots.uniq.each do |path|
      root = Pathname.new(path)
      puts "scanning #{root}"
      next unless root.directory?

      Dir.glob('**/*.git/config', base: root).each do |relative|
        repo_dir = root.join(relative).dirname
        out, status = Open3.capture2e('git', '-C', repo_dir.to_s,
                                      'config', '--unset-all', 'receive.denyNonFastForwards')
        # Exit code 5 means the key was not in the config — nothing to do.
        if status.exitstatus == 0
          unset += 1
          puts "unset in #{repo_dir}"
        elsif status.exitstatus != 5
          warn "git config failed in #{repo_dir}: #{out}"
        end
      end
    end

    puts "done: #{unset} gitconfig(s) cleaned"
  end
  # Repository backups (docs/repository_ha.md, RepoBackups). These run now,
  # whatever the backup window says, each repository under its backup lock.
  namespace :backup do
    desc 'Mark every non-empty repository as changed, so the next window backs it up (first enable)'
    task mark_all: :environment do
      marked = 0
      Repo.find_each do |repo|
        next if repo.empty_repo?

        RepoBackup.mark_changed(repo)
        marked += 1
      end
      puts "done: #{marked} repositories marked"
    end

    desc 'Restore-drill a sample of backups into scratch repositories: gitaly:backup:verify[3]'
    task :verify, [ :sample_size ] => :environment do |_t, args|
      sample = args[:sample_size].presence&.to_i || SystemSetting.get(:repo_backup, :verify_sample_size)
      RepoBackups::Verifier.new(sample_size: sample).call.each do |repo_id, ok|
        puts "#{ok ? 'ok    ' : 'FAILED'} repo #{repo_id}"
      end
    end
  end

  desc 'Back up the changed repositories now: gitaly:backup[auto|full|incremental]'
  task :backup, [ :mode ] => :environment do |_t, args|
    mode = args[:mode].presence || 'auto'
    abort "unknown mode #{mode}" unless %w[auto full incremental].include?(mode)

    scope = RepoBackup.active.where.not(changed_at: nil).joins(:repo)
    scope.find_each do |backup|
      repo = Repo.find_by(id: backup.repo_id)
      next unless repo

      step = nil
      locked = RepoBackups::Lock.with(repo.id) do |lock|
        step = RepoBackups::Runner.new(repo, lock:, mode:).call
      end
      puts "#{repo.path_with_namespace}: #{locked ? step || 'nothing to do' : 'busy, skipped'}"
    end
  end

  desc 'Restore repositories from their latest backup: gitaly:restore[namespace/repo], all without an argument'
  task :restore, [ :path ] => :environment do |_t, args|
    repos = if args[:path].present?
              Array(Repo.find_with_namespace(args[:path])).presence || abort("no repository #{args[:path]}")
            else
              Repo.all.find_each
            end
    repos.each do |repo|
      result = nil
      locked = RepoBackups::Lock.with(repo.id) do |lock|
        lock.renew!
        # A skipped restore (no backup) removes the repository it was called
        # for unless always_create is set: an existing repository keeps it and
        # is never touched; a missing one (after a disaster) goes without it,
        # so the missing backup is reported instead of "restored". The storage
        # is asked directly: a cached exists? may predate a lost storage
        raw = repo.repository.raw_repository
        result = GitalyClient::RepositoryService.new(raw).restore_backup(always_create: raw.exists?)
      end
      puts "#{repo.path_with_namespace}: #{locked ? (result == :skipped ? 'no backup' : 'restored') : 'busy, skipped'}"
    rescue GRPC::BadStatus => e
      puts "#{repo.path_with_namespace}: FAILED #{e.message}"
    end
  end
end
