# frozen_string_literal: true

class CreateOauthAccessTokens < ActiveRecord::Migration[8.1]
  def change
    create_table "oauth_access_tokens", id: :serial, comment: "OAuth 2.0 access tokens" do |t|
      t.integer "application_id"
      t.integer "available_access"
      t.string "content", default: "", null: false
      t.datetime "created_at", precision: nil, null: false
      t.string "description"
      t.integer "expires_in"
      t.string "provider_account"
      t.string "refresh_token"
      t.integer "resource_owner_id"
      t.datetime "revoked_at", precision: nil
      t.string "scopes"
      t.string "token", null: false
      t.datetime "updated_at", precision: nil
      t.index [ "application_id", "resource_owner_id", "created_at" ], name: "idx_oauth_token_app_owner_created"
      t.index [ "application_id" ], name: "idx_oauth_token_app"
      t.index [ "provider_account" ], name: "idx_oauth_token_provider_account"
      t.index [ "refresh_token" ], name: "uq_oauth_token_refresh_token", unique: true
      t.index [ "resource_owner_id", "application_id" ], name: "idx_oauth_token_owner_app"
      t.index [ "token" ], name: "uq_oauth_token_token", unique: true
    end
  end
end
