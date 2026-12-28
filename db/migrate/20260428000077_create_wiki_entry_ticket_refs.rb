# frozen_string_literal: true

class CreateWikiEntryTicketRefs < ActiveRecord::Migration[8.1]
  def change
    create_table "wiki_entry_ticket_refs" do |t|
      t.datetime "created_at", precision: nil, null: false
      t.integer "entry_id", null: false, comment: "FK -> wiki_entries"
      t.integer "team_id", null: false
      t.integer "ticket_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "entry_id" ], name: "idx_wiki_entry_ticket_entry_id"
      t.index [ "ticket_id", "entry_id" ], name: "uq_wiki_entry_ticket_ticket_entry_id", unique: true
    end
  end
end
