# frozen_string_literal: true

class CreateWikiEntryPermissions < ActiveRecord::Migration[8.1]
  def change
    create_table "wiki_entry_permissions" do |t|
      t.string "access_level", default: "none"
      t.datetime "created_at", precision: nil, null: false
      t.integer "entry_id", null: false, comment: "FK -> wiki_entries"
      t.integer "target_id"
      t.string "target_type"
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "entry_id", "target_type", "target_id" ], name: "idx_wiki_perm_entry_id_ttype_tid"
      t.index [ "target_type", "target_id" ], name: "idx_wiki_perm_ttype_tid"
      t.index [ "team_id", "entry_id" ], name: "idx_wiki_perm_team_entry_id"
    end
  end
end
