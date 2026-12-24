# frozen_string_literal: true

# The ticket ↔ knowledge base document link. Created with the first wiki as
# the replacement of ticket_doc_node_refs (20260428000077), but only its
# destroy side was ever written: no controller, service, API or seed creates
# a row, nothing reads the table, and no database held one. Tickets and
# knowledge base documents are not linked by design; the model, its two
# has_many lines, the recycle-bin destroy and the link / unlink log codes
# (1039 / 1040) went with it.
class DropWikiEntryTicketRefs < ActiveRecord::Migration[8.1]
  def up
    drop_table :wiki_entry_ticket_refs
  end

  def down
    # Recreated as 20260428000077 made it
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
