# frozen_string_literal: true

class CreateEmails < ActiveRecord::Migration[8.1]
  def change
    create_table "emails", id: :serial, comment: "User email addresses" do |t|
      t.integer "bits", default: 0, null: false
      t.datetime "confirmation_sent_at", precision: nil
      t.string "confirmation_token"
      t.datetime "confirmed_at", precision: nil
      t.datetime "created_at", precision: nil
      t.string "email", null: false
      t.string "state", default: "pending", null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "confirmation_token" ], name: "uq_emails_confirmation_token", unique: true
      t.index [ "email", "state" ], name: "idx_emails_email_state"
      t.index [ "user_id" ], name: "idx_emails_user"
      t.index [ "user_id" ], name: "uq_emails_user_commit", unique: true, where: "(((bits & 2) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
      t.index [ "user_id" ], name: "uq_emails_user_notification", unique: true, where: "(((bits & 8) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
      t.index [ "user_id" ], name: "uq_emails_user_primary", unique: true, where: "(((bits & 1) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
      t.index [ "user_id" ], name: "uq_emails_user_security", unique: true, where: "(((bits & 4) <> 0) AND ((state)::text = ANY (ARRAY[('active'::character varying)::text, ('imported'::character varying)::text])))"
    end
  end
end
