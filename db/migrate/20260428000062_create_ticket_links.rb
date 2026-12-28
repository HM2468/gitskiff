# frozen_string_literal: true

class CreateTicketLinks < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_links" do |t|
      t.integer "author_id"
      t.datetime "created_at", precision: nil, null: false
      t.string "ref_type", default: "normal", null: false
      t.string "source_type", default: "Ticket", null: false
      t.integer "target_id", null: false
      t.integer "ticket_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "target_id" ], name: "idx_ticket_links_tid"
      t.index [ "ticket_id", "target_id", "source_type" ], name: "uq_ticket_links_ticket_tid_source_type", unique: true
      t.index [ "ticket_id" ], name: "idx_ticket_links_ticket"
    end
  end
end
