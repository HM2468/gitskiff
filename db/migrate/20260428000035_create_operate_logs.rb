# frozen_string_literal: true

class CreateOperateLogs < ActiveRecord::Migration[8.1]
  def change
    create_table "operate_logs", id: :serial, comment: "Operation logs" do |t|
      t.integer "after_change_id"
      t.text "after_change_value"
      t.integer "before_change_id"
      t.text "before_change_value"
      t.string "change_type", limit: 60
      t.datetime "created_at", precision: nil
      t.jsonb "metadata"
      t.integer "operated_by_id"
      t.string "operated_by_type", limit: 60
      t.integer "state_type"
      t.integer "target_id"
      t.string "target_type", limit: 60
      t.integer "through_id"
      t.string "through_type", limit: 60
      t.text "through_value"
      t.integer "ticket_field_id"
      t.datetime "updated_at", precision: nil
      t.integer "user_id"
      t.index [ "metadata" ], name: "idx_operate_logs_metadata", using: :gin
      t.index [ "state_type" ], name: "idx_operate_logs_state_type"
      t.index [ "target_id", "target_type", "id" ], name: "idx_operate_logs_tid_ttype_id"
      t.index [ "ticket_field_id" ], name: "idx_operate_logs_ticket_field_id"
      t.index [ "user_id", "created_at" ], name: "idx_operate_logs_user_id_created_at"
    end
  end
end
