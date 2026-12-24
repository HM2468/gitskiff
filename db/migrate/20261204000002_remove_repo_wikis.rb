# frozen_string_literal: true

# Repository wikis were removed: team documentation is the knowledge base,
# repository documentation lives in the repository. This drops the page
# index and the space records. The wiki Git storage (<storage>/wikis) is
# not touched here — an operator removes that directory by hand, e.g. by
# moving it into the storage's trash, where Gitaly's trash cleanup purges
# it after the retention window.
class RemoveRepoWikis < ActiveRecord::Migration[8.1]
  def change
    drop_table :wiki_nodes do |t|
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

    drop_table :wiki_spaces do |t|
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

    # The "new repository wiki page" template went with the feature; its
    # custom rows are deleted and not restored by a rollback.
    execute "DELETE FROM team_templates WHERE kind = 'repo_wiki'"
  end
end
