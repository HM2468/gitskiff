# frozen_string_literal: true

class CreateRepoMembers < ActiveRecord::Migration[8.1]
  def change
    create_table "repo_members", comment: "Repo-level members with explicit access level" do |t|
      t.integer "access_level", null: false
      t.datetime "created_at", null: false
      t.bigint "invited_by_id"
      t.bigint "repo_id", null: false
      t.datetime "updated_at", null: false
      t.bigint "user_id", null: false
      t.index [ "repo_id", "access_level" ], name: "idx_repo_members_repo_access_level"
      t.index [ "repo_id", "user_id" ], name: "idx_repo_members_repo_user", unique: true
      t.index [ "user_id" ], name: "idx_repo_members_user"
    end
  end
end
