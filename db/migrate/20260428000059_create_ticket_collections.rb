# frozen_string_literal: true

class CreateTicketCollections < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_collections", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.integer "ticket_id", default: 0
      t.datetime "updated_at", precision: nil
      t.integer "user_id", default: 0
      t.index [ "ticket_id", "user_id" ], name: "uq_ticket_collect_ticket_user", unique: true
      t.index [ "user_id" ], name: "idx_ticket_collect_user"
    end
  end
end
