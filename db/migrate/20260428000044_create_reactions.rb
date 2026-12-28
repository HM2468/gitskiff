# frozen_string_literal: true

class CreateReactions < ActiveRecord::Migration[8.1]
  def change
    create_table "reactions", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.integer "target_id"
      t.string "target_type", limit: 50, default: "Comment"
      t.string "text", limit: 20
      t.datetime "updated_at", precision: nil
      t.integer "user_id"
      t.index [ "target_id", "target_type" ], name: "idx_reactions_tid_ttype"
      t.index [ "user_id" ], name: "idx_reactions_user"
    end
  end
end
