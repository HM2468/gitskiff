# frozen_string_literal: true

class CreateNotifyLogs < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_logs" do |t|
      t.datetime "created_at", null: false
      t.text "error_message"
      t.integer "http_status"
      t.bigint "notify_delivery_id", null: false
      t.jsonb "request_headers", default: {}, null: false
      t.text "response_body"
      t.jsonb "response_headers", default: {}, null: false
      t.integer "status", default: 0, null: false
      t.datetime "updated_at", null: false
      t.index [ "notify_delivery_id" ], name: "idx_notify_logs_delivery"
      t.index [ "status" ], name: "idx_notify_logs_status"
    end
  end
end
