# frozen_string_literal: true

class CreateOauthAccessGrants < ActiveRecord::Migration[8.1]
  def change
    create_table "oauth_access_grants", id: :serial, comment: "OAuth access grants" do |t|
      t.integer "application_id", null: false
      t.datetime "created_at", precision: nil, null: false
      t.integer "expires_in", null: false
      t.text "redirect_uri", null: false
      t.integer "resource_owner_id", null: false
      t.datetime "revoked_at", precision: nil
      t.string "scopes"
      t.string "token", null: false
      t.index [ "application_id", "resource_owner_id" ], name: "idx_oauth_grant_app_owner"
      t.index [ "resource_owner_id" ], name: "idx_owner_id"
      t.index [ "token" ], name: "uq_oauth_grant_token", unique: true
    end
  end
end
