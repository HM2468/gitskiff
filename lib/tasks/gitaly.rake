# frozen_string_literal: true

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

      # Repository relative paths end in .git (repos/<h>/<h>/<sha>.git, wikis/...).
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
end
