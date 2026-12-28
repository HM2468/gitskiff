# frozen_string_literal: true

class CreateGpgSignatures < ActiveRecord::Migration[8.1]
  def change
    create_table "gpg_signatures", id: :serial do |t|
      t.text "commit_sha"
      t.datetime "created_at", precision: nil
      t.integer "gpg_key_id"
      t.text "gpg_key_primary_keyid"
      t.integer "gpg_key_subkey_id"
      t.text "gpg_key_user_email"
      t.text "gpg_key_user_name"
      t.integer "repo_id"
      t.string "type", limit: 30, default: "GpgSignatures::Commit", null: false
      t.datetime "updated_at", precision: nil
      t.integer "verification_status", default: 0, null: false
      t.index [ "commit_sha" ], name: "uq_gpg_sig_commit", unique: true
      t.index [ "gpg_key_id" ], name: "idx_gpg_sig_key"
      t.index [ "gpg_key_primary_keyid" ], name: "idx_gpg_sig_primary_key"
      t.index [ "gpg_key_subkey_id" ], name: "idx_gpg_sig_subkey"
      t.index [ "repo_id" ], name: "idx_gpg_sig_repo"
    end
  end
end
