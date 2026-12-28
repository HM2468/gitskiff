# frozen_string_literal: true

class CreateUsers < ActiveRecord::Migration[8.1]
  def change
    create_table "users", id: :serial, comment: "Users" do |t|
      t.boolean "admin", default: false, null: false
      t.string "avatar"
      t.datetime "confirmation_sent_at", precision: nil
      t.string "confirmation_token", limit: 64
      t.datetime "confirmed_at", precision: nil
      t.datetime "created_at", precision: nil
      t.string "email"
      t.string "encrypted_password", limit: 80
      t.integer "failed_attempts", default: 0
      t.datetime "locked_at", precision: nil
      t.string "motto", default: "Hi, every one!", null: false
      t.string "name"
      t.boolean "need_change_password", default: false, null: false
      t.datetime "remember_created_at", precision: nil
      t.datetime "reset_password_sent_at", precision: nil
      t.string "reset_password_token", limit: 64
      t.integer "role", default: 0
      t.integer "sign_in_count", default: 0
      t.string "state", limit: 20
      t.datetime "updated_at", precision: nil
      t.string "username"
      t.index [ "admin" ], name: "idx_users_admin"
      t.index [ "confirmation_token" ], name: "uq_users_confirmation_token", unique: true
      t.index [ "email" ], name: "uq_users_email", unique: true
      t.index [ "name" ], name: "idx_users_name"
      t.index [ "reset_password_token" ], name: "uq_users_reset_password_token", unique: true
      t.index [ "username" ], name: "idx_users_username"
    end
  end
end
