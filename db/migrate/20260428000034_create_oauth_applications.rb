# frozen_string_literal: true

class CreateOauthApplications < ActiveRecord::Migration[8.1]
  def change
    create_table "oauth_applications", id: :serial, comment: "OAuth applications" do |t|
      t.integer "access_limit", default: 10000
      t.datetime "created_at", precision: nil
      t.text "description", null: false
      t.string "logo"
      t.string "name", null: false
      t.string "oauth_type", default: "User"
      t.string "provider_type"
      t.text "redirect_uri", null: false
      t.string "scopes", default: "", null: false
      t.string "secret", null: false
      t.string "site_url", null: false
      t.integer "team_id", default: 0
      t.string "uid", null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "team_id", "uid" ], name: "idx_oauth_app_team_uid"
      t.index [ "uid" ], name: "uq_oauth_app_uid", unique: true
    end
  end
end
