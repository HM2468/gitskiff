# frozen_string_literal: true

class CreateWikiNodes < ActiveRecord::Migration[8.1]
  def change
    create_table "wiki_nodes" do |t|
      t.datetime "created_at", precision: nil, null: false
      t.integer "creator_id", default: 0
      t.integer "editor_id", default: 0
      t.string "extname", default: ""
      t.string "git_path", limit: 1024, default: "", null: false, comment: "Full path inside wiki repo e.g. 'Home' or 'docs/api-guide/Intro'"
      t.datetime "last_updated_at", precision: nil
      t.string "name", limit: 1024, null: false
      t.string "node_type", default: "unknown", null: false
      t.integer "parent_id", default: 0, null: false
      t.integer "sort_order", default: 0, comment: "display order"
      t.integer "space_id", null: false, comment: "FK -> wiki_spaces"
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "git_path" ], name: "idx_wiki_nodes_git_path"
      t.index [ "space_id", "parent_id" ], name: "idx_wiki_nodes_space_id_parent"
      t.index [ "space_id" ], name: "idx_wiki_nodes_space_id"
    end
  end
end
