# frozen_string_literal: true

# OAuth discovery for AI agents: RFC 8707 resource indicators on grants and
# tokens, RFC 7591 dynamically registered clients (no owning user).
class AddOauthResourceAndDynamicRegistration < ActiveRecord::Migration[8.1]
  def change
    add_column :oauth_access_grants, :resource, :string
    add_column :oauth_access_tokens, :resource, :string

    add_column :oauth_applications, :dynamically_registered, :boolean, default: false, null: false
    change_column_null :oauth_applications, :user_id, true
  end
end
