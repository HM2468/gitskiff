# frozen_string_literal: true

class CreateKeys < ActiveRecord::Migration[8.1]
  def change
    create_table "keys", id: :serial, comment: "SSH public keys" do |t|
      t.datetime "created_at", precision: nil
      t.string "fingerprint"
      t.text "key"
      t.text "key_content"
      t.string "key_owner", default: ""
      t.string "key_salt"
      t.string "key_type"
      t.datetime "last_visited_at", precision: nil
      t.string "sha256_fingerprint"
      t.string "title", limit: 255
      t.string "type"
      t.datetime "updated_at", precision: nil
      t.integer "used_count", default: 0, null: false
      t.integer "user_id"
      t.index [ "fingerprint" ], name: "idx_keys_fingerprint"
      t.index [ "key" ], name: "idx_keys_key"
      t.index [ "key_content" ], name: "idx_keys_key_content"
      t.index [ "sha256_fingerprint" ], name: "uq_keys_sha256_fingerprint", unique: true
      t.index [ "user_id" ], name: "idx_keys_user"
    end
  end
end
