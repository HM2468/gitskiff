# frozen_string_literal: true

class CreateWikiSpaces < ActiveRecord::Migration[8.1]
  def change
    create_table "wiki_spaces" do |t|
      t.integer "category_id", default: 0, comment: "wiki subgroup / category"
      t.datetime "created_at", precision: nil, null: false
      t.integer "creator_id"
      t.text "description"
      t.datetime "last_updated_at", precision: nil
      t.string "name", null: false
      t.string "path", null: false
      t.integer "repo_id", null: false
      t.string "space_path", default: "", null: false, comment: "Directory prefix inside wiki repo. '' for repo wiki, 'docs/{path}' for team KB"
      t.integer "team_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "repo_id" ], name: "idx_wiki_spaces_repo"
      t.index [ "team_id", "path", "repo_id" ], name: "uq_wiki_spaces_team_path_repo", unique: true
      t.index [ "team_id" ], name: "idx_wiki_spaces_team"
    end
  end
end
