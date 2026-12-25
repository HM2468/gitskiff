# frozen_string_literal: true

# The backup state of one repository: which chain of gitaly server-side
# backups is current and what the next backup step has to be (see
# RepoBackups::Schedule). It only schedules and reports; a restore reads the
# backup storage itself.
#
# changed_at is the one input of the schedule: repo.push_code and
# repo.push_tag set it (Git::MarkRepoChangedJob), so only repositories with
# writes since their last backup are backed up. A repository without a row
# has never been written to through a push and has nothing to back up.
#
# The row outlives the repository (repo_deleted_at): its backups are deleted
# once the repository's trash retention is over (Git::TrashCleanupJob).
class RepoBackup < ActiveRecord::Base
  STATUSES = %w[ok skipped failed].freeze

  belongs_to :repo, optional: true

  validates :disk_path, presence: true
  validates :last_status, inclusion: { in: STATUSES }, allow_nil: true

  scope :active, -> { where(repo_deleted_at: nil) }

  # Records a write to repo: one upsert, safe to call from every push
  def self.mark_changed(repo, at: Time.current)
    upsert({ repo_id: repo.id, disk_path: repo.disk_path, changed_at: at, created_at: at, updated_at: at },
           unique_by: :repo_id, update_only: %i[disk_path changed_at])
  end

  # The repository is gone: its backups stay until the trash retention is over
  def self.mark_repo_deleted(repo_id, at: Time.current)
    where(repo_id:).update_all(repo_deleted_at: at, updated_at: at)
  end

  # Whether a write happened after time (nil: never backed up)
  def changed_since?(time)
    changed_at.present? && (time.nil? || changed_at > time)
  end

  # The gitaly repository the backups belong to (also after the repository
  # was deleted): storage of the current chain, else of the repository
  def git_repository(storage = backup_storage)
    GitObject::Repository.new(storage || repo&.storages, disk_path)
  end
end
