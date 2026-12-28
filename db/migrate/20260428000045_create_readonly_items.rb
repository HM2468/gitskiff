# frozen_string_literal: true

class CreateReadonlyItems < ActiveRecord::Migration[8.1]
  def change
    create_table "readonly_items", id: :serial do |t|
      t.string "branch"
      t.datetime "created_at", precision: nil
      t.integer "creator_id"
      t.string "path"
      t.integer "repo_id"
      t.datetime "updated_at", precision: nil
      t.index [ "repo_id", "branch", "path" ], name: "idx_readonly_repo_branch_path"
    end
  end
end
