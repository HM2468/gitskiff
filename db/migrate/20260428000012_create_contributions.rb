# frozen_string_literal: true

class CreateContributions < ActiveRecord::Migration[8.1]
  def change
    create_table "contributions", id: :serial, comment: "User contribution records" do |t|
      t.text "contribution"
      t.integer "count", default: 0
      t.datetime "created_at", precision: nil
      t.string "date"
      t.date "date_time"
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "user_id", "created_at" ], name: "idx_contributions_user_created"
      t.index [ "user_id", "date_time", "count" ], name: "idx_contributions_user_date_time_count"
    end
  end
end
