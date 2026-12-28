# frozen_string_literal: true

class CreateWikiEntries < ActiveRecord::Migration[8.1]
  def change
    create_table "wiki_entries" do |t|
      t.datetime "created_at", precision: nil, null: false
      t.integer "creator_id", default: 0
      t.datetime "deleted_at", precision: nil
      t.string "entry_type", null: false, comment: "polymorphic type: 'WikiSpace' | 'Folder' | 'AttachFile'"
      t.boolean "is_top", default: false
      t.string "name", null: false
      t.integer "parent_id", default: 0, null: false
      t.string "password"
      t.integer "public", default: 0
      t.integer "repo_id", default: 0
      t.integer "sort", default: 0
      t.integer "status", default: 0
      t.integer "target_id", default: 0, null: false, comment: "polymorphic FK to entry_type record"
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "entry_type", "target_id" ], name: "idx_wiki_entry_entry_type_tid"
      t.index [ "team_id", "entry_type", "target_id" ], name: "idx_wiki_entry_team_entry_type_tid"
    end
  end
end
