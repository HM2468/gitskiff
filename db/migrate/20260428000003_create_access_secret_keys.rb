# frozen_string_literal: true

class CreateAccessSecretKeys < ActiveRecord::Migration[8.1]
  def change
    create_table "access_secret_keys", id: :serial, comment: "API authentication secret keys" do |t|
      t.string "app_key", null: false
      t.datetime "created_at", precision: nil
      t.integer "failed_count", default: 0
      t.text "private_key"
      t.text "public_key"
      t.integer "succeed_count", default: 0
      t.datetime "updated_at", precision: nil
      t.index [ "app_key" ], name: "uq_access_key_app_key", unique: true
    end
  end
end
