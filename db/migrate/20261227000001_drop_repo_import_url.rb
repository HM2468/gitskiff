# frozen_string_literal: true

# Repository import was removed (hosts are migrated with script/migrate-repos),
# so its column and the leftover daily limit setting go with it.
class DropRepoImportUrl < ActiveRecord::Migration[8.1]
  def up
    remove_index :repos, :import_url, name: 'idx_repos_import_url'
    remove_column :repos, :import_url
    execute "UPDATE system_settings SET value = value - 'repo_import_daily_limit' WHERE key = 'limits'"
  end

  def down
    add_column :repos, :import_url, :string, default: ''
    add_index :repos, :import_url, name: 'idx_repos_import_url'
  end
end
