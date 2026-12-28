# frozen_string_literal: true

class CreateRepos < ActiveRecord::Migration[8.1]
  def change
    create_table "repos", id: :serial, comment: "Repositories" do |t|
      t.boolean "archived", default: false, null: false
      t.integer "bits", default: 19, null: false
      t.string "come_from"
      t.datetime "created_at", precision: nil
      t.integer "creator_id"
      t.string "default_branch"
      t.text "description"
      t.string "disk_path", limit: 540
      t.string "homepage"
      t.string "import_url", default: ""
      t.integer "lang_id", default: 0
      t.text "lang_stats"
      t.datetime "last_activity_at", precision: nil
      t.datetime "last_push_at", precision: nil
      t.integer "min_pr_reviewers", default: 1, null: false
      t.string "name"
      t.string "name_new"
      t.integer "namespace_id"
      t.string "path"
      t.string "path_new"
      t.string "pr_merge_option", default: "merge", null: false
      t.integer "repo_size", default: 0, null: false
      t.string "storages"
      t.integer "team_id", default: 0, null: false
      t.string "type", limit: 64
      t.datetime "updated_at", precision: nil
      t.string "visibility", limit: 16, default: "public", null: false
      t.integer "webhook_count", default: 0, null: false
      t.index "namespace_id, lower((path)::text)", name: "idx_repos_path_ns_ci"
      t.index [ "bits" ], name: "idx_repos_bits"
      t.index [ "creator_id" ], name: "idx_repos_creator"
      t.index [ "disk_path" ], name: "idx_repos_disk_path"
      t.index [ "import_url" ], name: "idx_repos_import_url"
      t.index [ "namespace_id", "created_at" ], name: "idx_repos_ns_created"
      t.index [ "namespace_id", "name_new" ], name: "uq_repos_ns_name_new", unique: true
      t.index [ "namespace_id", "path_new" ], name: "uq_repos_ns_path_new", unique: true
      t.index [ "namespace_id" ], name: "idx_repos_ns"
      t.index [ "path", "namespace_id" ], name: "uq_repos_path_ns", unique: true
      t.index [ "team_id" ], name: "idx_repos_team"
      t.index [ "type" ], name: "idx_repos_type"
    end
  end
end
