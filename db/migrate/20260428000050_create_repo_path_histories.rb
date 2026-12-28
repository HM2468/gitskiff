# frozen_string_literal: true

class CreateRepoPathHistories < ActiveRecord::Migration[8.1]
  def change
    create_table "repo_path_histories", id: :serial do |t|
      t.datetime "applied_time", precision: nil, null: false
      t.string "belongs_namespace_path", default: "", null: false
      t.datetime "created_at", precision: nil, null: false
      t.boolean "deleted", default: false, null: false
      t.boolean "disabled", default: false, null: false
      t.integer "repo_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.string "used_path", default: "", null: false
      t.index [ "belongs_namespace_path", "used_path", "repo_id" ], name: "uq_rph_on_bnspath_and_upath_and_rid", unique: true
      t.index [ "repo_id", "applied_time" ], name: "idx_rph_on_repo_id_and_time"
      t.index [ "used_path", "applied_time" ], name: "idx_pph_on_upath_and_time"
    end
  end
end
