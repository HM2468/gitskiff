# frozen_string_literal: true

class CreateNotifyDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_deliveries" do |t|
      t.integer "attempts_count", default: 0, null: false
      t.string "channel", null: false
      t.datetime "created_at", null: false
      t.datetime "delivered_at"
      t.string "idempotency_key", null: false
      t.boolean "inbox_direct", default: false, null: false
      t.boolean "inbox_mention", default: false, null: false
      t.boolean "inbox_muted", default: false, null: false
      t.boolean "inbox_read", default: false, null: false
      t.text "last_error"
      t.bigint "notify_event_id", null: false
      t.jsonb "payload", default: {}, null: false
      t.bigint "recipient_id"
      t.string "recipient_type"
      t.bigint "repo_id"
      t.datetime "scheduled_at"
      t.integer "status", default: 0, null: false
      t.bigint "target_id"
      t.string "target_type"
      t.datetime "updated_at", null: false
      t.index [ "channel" ], name: "idx_notify_delivery_channel"
      t.index [ "idempotency_key" ], name: "uq_notify_delivery_idempotency_key", unique: true
      t.index [ "notify_event_id" ], name: "idx_notify_delivery_event"
      t.index [ "recipient_id", "inbox_mention", "inbox_read", "updated_at" ], name: "idx_nd_inbox", where: "((channel)::text = 'database'::text)"
      t.index [ "recipient_id", "repo_id", "inbox_read" ], name: "idx_nd_repo", where: "((channel)::text = 'database'::text)"
      t.index [ "recipient_type", "recipient_id" ], name: "idx_notify_delivery_rcpt_type_rcpt"
      t.index [ "scheduled_at" ], name: "idx_notify_delivery_scheduled_at"
      t.index [ "status" ], name: "idx_notify_delivery_status"
      t.index [ "target_type", "target_id" ], name: "idx_notify_delivery_ttype_tid"
    end
  end
end
