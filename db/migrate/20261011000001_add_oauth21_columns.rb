# frozen_string_literal: true

# OAuth 2.1 (Doorkeeper): PKCE on authorization codes, public clients,
# refresh token rotation and last-used tracking of access tokens.
class AddOauth21Columns < ActiveRecord::Migration[8.1]
  def change
    add_column :oauth_access_grants, :code_challenge, :string
    add_column :oauth_access_grants, :code_challenge_method, :string

    add_column :oauth_applications, :confidential, :boolean, default: true, null: false

    add_column :oauth_access_tokens, :previous_refresh_token, :string, default: '', null: false
    add_column :oauth_access_tokens, :last_used_at, :datetime
  end
end
