# frozen_string_literal: true

# Per-user MCP OAuth applications (AI agents settings page): one boolean flag
# marks the application auto-created with each account. It is edit-only
# (destroy is refused) and hidden from the Applications settings page, so the
# flag drives both filtering and the guard. The partial unique index keeps it
# to one MCP application per user.
class AddMcpFlagToOauthApplications < ActiveRecord::Migration[8.1]
  def up
    add_column :oauth_applications, :mcp, :boolean, default: false, null: false
    add_index :oauth_applications, :user_id, unique: true, where: 'mcp', name: 'uq_oauth_app_mcp_user'
  end

  def down
    remove_index :oauth_applications, name: 'uq_oauth_app_mcp_user'
    remove_column :oauth_applications, :mcp
  end
end
