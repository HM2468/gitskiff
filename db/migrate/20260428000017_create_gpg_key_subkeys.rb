# frozen_string_literal: true

class CreateGpgKeySubkeys < ActiveRecord::Migration[8.1]
  def change
    create_table "gpg_key_subkeys", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.text "fingerprint"
      t.integer "gpg_key_id"
      t.text "keyid"
      t.datetime "updated_at", precision: nil
      t.index [ "fingerprint" ], name: "uq_gpg_subkey_fingerprint", unique: true
      t.index [ "gpg_key_id" ], name: "idx_gpg_subkey_key"
      t.index [ "keyid" ], name: "uq_gpg_subkey_keyid", unique: true
    end
  end
end
