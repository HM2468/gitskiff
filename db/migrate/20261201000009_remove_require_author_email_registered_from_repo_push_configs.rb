# frozen_string_literal: true

# The pusher-email push rule had no switch on the Push Rules page. "Commit
# Ownership" (restrict_push_own_commit) already requires the author to be
# the pusher, and "Registered Author" (require_registered_author) any
# registered user, so the hidden rule goes.
class RemoveRequireAuthorEmailRegisteredFromRepoPushConfigs < ActiveRecord::Migration[8.1]
  def change
    remove_column :repo_push_configs, :require_author_email_registered, :boolean, default: false
  end
end
