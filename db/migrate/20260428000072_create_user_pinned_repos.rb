# frozen_string_literal: true

class CreateUserPinnedRepos < ActiveRecord::Migration[8.1]
  def change
    create_table "user_pinned_repos", id: :serial, comment: "Pinned repositories for users" do |t|
      t.datetime "created_at", precision: nil
      t.integer "order", null: false
      t.integer "repo_id", null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "repo_id", "user_id" ], name: "uq_user_pin_repo_repo_user", unique: true
      t.index [ "user_id", "order" ], name: "idx_user_pin_repo_user_order"
    end
  end
end
