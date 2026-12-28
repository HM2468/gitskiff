# frozen_string_literal: true

class CreatePersonalAccessTokens < ActiveRecord::Migration[8.1]
  def change
    create_table "personal_access_tokens", comment: "Personal access tokens (API v2 / git over HTTP)" do |t|
      t.datetime "created_at", null: false
      t.datetime "expires_at"
      t.datetime "last_used_at"
      t.string "name", limit: 100, null: false
      t.datetime "revoked_at"
      t.text "scopes", default: [], null: false, array: true
      t.string "token_digest", limit: 64, null: false
      t.string "token_prefix", limit: 12, null: false
      t.datetime "updated_at", null: false
      t.integer "user_id", null: false
      t.index [ "token_digest" ], name: "idx_pats_token_digest", unique: true
      t.index [ "user_id", "name" ], name: "idx_pats_user_name", unique: true
      t.index [ "user_id" ], name: "idx_pats_user"
    end
  end
end
