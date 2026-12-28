# frozen_string_literal: true

class CreatePhones < ActiveRecord::Migration[8.1]
  def change
    create_table "phones", id: :serial, comment: "User phone numbers" do |t|
      t.string "captcha", limit: 20
      t.datetime "created_at", precision: nil
      t.datetime "expire_time", precision: nil
      t.string "from", limit: 20
      t.string "phone", limit: 20, null: false
      t.integer "state", default: 0
      t.datetime "updated_at", precision: nil
      t.integer "user_id"
      t.index [ "phone", "state" ], name: "idx_phones_phone_state"
      t.index [ "user_id" ], name: "idx_phones_user"
    end
  end
end
