# frozen_string_literal: true

# One row per repository that has, or will get, server-side backups
# (RepoBackups::Runner). The row schedules and reports; restoring does not
# need it, the backup storage's LATEST pointers and manifests are the truth.
#
# The row outlives its repository: repo_id has no foreign key, and disk_path /
# backup_storage say where the backups are, so they can be deleted once the
# repository's trash retention is over (Git::TrashCleanupJob).
class CreateRepoBackups < ActiveRecord::Migration[8.1]
  def change
    create_table :repo_backups do |t|
      t.bigint   :repo_id,            null: false
      # The backup path (gitaly's vanity repository), without .git
      t.string   :disk_path,          null: false
      # The storage the current chain was taken from; a different storage
      # means the repository moved and the next backup is full
      t.string   :backup_storage
      # The full backup the current chain starts with
      t.string   :base_backup_id
      t.datetime :base_created_at
      t.string   :latest_backup_id
      t.datetime :latest_at
      t.integer  :steps,              null: false, default: 0
      # Set by repo.push_code / repo.push_tag (Git::MarkRepoChangedJob)
      t.datetime :changed_at
      # CalculateChecksum taken right before the latest backup
      t.string   :backed_up_checksum
      # A full backup is due: Sunday's did not complete, or an increment failed
      t.boolean  :pending_full,       null: false, default: false
      t.string   :last_status
      t.text     :last_error
      t.datetime :last_attempt_at
      # The Sunday checksum check that runs for rows without changes
      t.datetime :checked_at
      t.datetime :last_pruned_at
      # The restore drill (RepoBackups::Verifier)
      t.datetime :verified_at
      t.boolean  :verified_ok
      t.datetime :repo_deleted_at

      t.timestamps
    end

    add_index :repo_backups, :repo_id, unique: true
    add_index :repo_backups, :changed_at
    add_index :repo_backups, :pending_full, where: 'pending_full'
    add_index :repo_backups, :repo_deleted_at, where: 'repo_deleted_at IS NOT NULL'
  end
end
