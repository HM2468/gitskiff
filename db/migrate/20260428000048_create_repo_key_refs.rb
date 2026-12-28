# frozen_string_literal: true

class CreateRepoKeyRefs < ActiveRecord::Migration[8.1]
  def change
    create_table "repo_key_refs", id: :serial, comment: "Deploy key - repository mappings" do |t|
      t.datetime "created_at", precision: nil
      t.integer "deploy_key_id", null: false
      t.boolean "enabled", default: true
      t.integer "repo_id", null: false
      t.datetime "updated_at", precision: nil
      t.index [ "deploy_key_id", "enabled", "repo_id" ], name: "idx_repo_key_refs_deploy_key_id_enabled_repo"
      t.index [ "repo_id", "deploy_key_id" ], name: "idx_repo_key_refs_repo_deploy_key_id"
    end
  end
end
