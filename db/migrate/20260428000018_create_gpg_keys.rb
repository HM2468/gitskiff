# frozen_string_literal: true

class CreateGpgKeys < ActiveRecord::Migration[8.1]
  def change
    create_table "gpg_keys", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.text "fingerprint"
      t.text "key"
      t.text "primary_keyid"
      t.datetime "updated_at", precision: nil
      t.integer "user_id"
      t.index [ "fingerprint" ], name: "uq_gpg_keys_fingerprint", unique: true
      t.index [ "primary_keyid" ], name: "uq_gpg_keys_primary_keyid", unique: true
      t.index [ "user_id" ], name: "idx_gpg_keys_user"
    end
  end
end
