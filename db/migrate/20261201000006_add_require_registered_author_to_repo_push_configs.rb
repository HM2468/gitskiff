# frozen_string_literal: true

# Push rule: every new commit's author email must belong to a registered,
# active user (the same match Git::ProcessCommitMessagesJob uses to credit
# commit-message actions). Off by default.
class AddRequireRegisteredAuthorToRepoPushConfigs < ActiveRecord::Migration[8.1]
  def change
    add_column :repo_push_configs, :require_registered_author, :boolean, default: false, null: false
  end
end
