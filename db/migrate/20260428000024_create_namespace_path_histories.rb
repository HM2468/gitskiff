# frozen_string_literal: true

class CreateNamespacePathHistories < ActiveRecord::Migration[8.1]
  def change
    create_table "namespace_path_histories", id: :serial do |t|
      t.datetime "applied_time", precision: nil, null: false
      t.datetime "created_at", precision: nil, null: false
      t.boolean "deleted", default: false, null: false
      t.boolean "disabled", default: false, null: false
      t.integer "namespace_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.string "used_path", default: "", null: false
      t.index [ "namespace_id", "applied_time" ], name: "idx_nph_on_space_id_and_time"
      t.index [ "used_path", "applied_time" ], name: "idx_nph_on_used_path_and_time"
      t.index [ "used_path", "namespace_id" ], name: "uq_nph_on_used_path_and_namespace_id", unique: true
    end
  end
end
