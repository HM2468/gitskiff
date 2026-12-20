# frozen_string_literal: true

# repos.repo_size held whole megabytes: Gitaly reports the on-disk size in
# kibibytes (RepositorySize), the size was divided by 1024 and rounded to
# two decimals, and the integer column kept only the truncated part — a
# repository under one megabyte read 0, 1.9 MiB read 1. The column becomes a
# bigint that stores the kibibytes as they come (Gitaly's own unit, one KiB
# of resolution, no float), and the stored megabytes are scaled up. They were
# counted at each repository's last import, first push, merge, clear or
# garbage collection, so a scaled value keeps its old accuracy of one
# megabyte until the next recount. A rollback scales down and truncates.
class StoreRepoSizeInKib < ActiveRecord::Migration[8.1]
  def up
    change_column :repos, :repo_size, :bigint

    execute <<~SQL
      UPDATE repos SET repo_size = repo_size * 1024;
    SQL
  end

  def down
    execute <<~SQL
      UPDATE repos SET repo_size = repo_size / 1024;
    SQL

    change_column :repos, :repo_size, :integer
  end
end
