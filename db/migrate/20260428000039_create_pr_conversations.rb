# frozen_string_literal: true

class CreatePrConversations < ActiveRecord::Migration[8.1]
  def change
    create_table "pr_conversations", id: :serial do |t|
      t.datetime "created_at", precision: nil, null: false
      t.integer "pull_request_id", null: false
      t.integer "resource_object_id", null: false
      t.string "resource_object_type", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "pull_request_id", "id", "updated_at" ], name: "pr_conversation_select_key"
      t.index [ "resource_object_id", "resource_object_type" ], name: "pr_conversation_resource_uniq_key", unique: true
    end
  end
end
