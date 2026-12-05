# frozen_string_literal: true

require 'open3'
require 'securerandom'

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

  # One-off cleanup shipped with the removal of repository wikis: Rails no
  # longer writes <storage>/wikis (the hidden Git repository behind every
  # repository wiki), and nothing removes what earlier deployments left
  # behind — Gitaly's housekeeping only knows the repositories Rails still
  # addresses. This task moves that directory into the storage trash under
  # a name the CleanupTrash sweep of Git::TrashCleanupJob purges after the
  # regular retention window ("<name>_<unix-time>.del").
  #
  # Same locality rules as remove_info_attributes: storages that are not a
  # local directory of the Rails process (Praefect nodes) need the same
  # move done by an operator. Idempotent — storages without a wikis/
  # directory are skipped. Run it after the remove_repo_wikis migration.
  desc 'Move the leftover repository wiki storage on the local storages into their trash'
  task trash_repo_wikis: :environment do
    moved = 0
    roots = []

    storages = Gitskiff.config.repositories&.storages
    roots.concat(storages.values.filter_map { |storage| storage['path'].presence }) if storages
    roots << Gitskiff.config.gitskiff.repos_path if Gitskiff.config.gitskiff.repos_path.present?

    roots.uniq.each do |path|
      root = Pathname.new(path)
      puts "scanning #{root}"
      next unless root.directory?

      wikis = root.join('wikis')
      next unless wikis.directory?

      trash = root.join('trash')
      trash.mkdir unless trash.directory?
      target = trash.join("repo_wikis_#{SecureRandom.hex(4)}_#{Time.current.to_i}.del")
      File.rename(wikis, target)
      moved += 1
      puts "moved #{wikis} to #{target}"
    end

    puts "done: #{moved} wiki storage directory/directories moved to trash"
  end
end
