# frozen_string_literal: true

class CreateNamespaces < ActiveRecord::Migration[8.1]
  def change
    create_table "namespaces", id: :serial, comment: "Namespaces" do |t|
      t.string "address"
      t.string "complete_name"
      t.string "complete_path"
      t.datetime "created_at", precision: nil
      t.bigint "entity_id"
      t.string "initial_branch", default: "master"
      t.string "kind", default: "user", null: false
      t.string "name"
      t.integer "owner_id", null: false
      t.integer "parent_id", default: 0, null: false
      t.string "path"
      t.datetime "updated_at", precision: nil
      t.index "lower((complete_path)::text)", name: "idx_namespaces_complete_path_ci", unique: true
      t.index [ "complete_path" ], name: "uq_namespaces_complete_path", unique: true
      t.index [ "kind", "entity_id" ], name: "index_namespaces_on_kind_and_entity_id", unique: true
      t.index [ "kind" ], name: "index_namespaces_on_kind"
      t.index [ "name" ], name: "idx_namespaces_name"
      t.index [ "parent_id", "updated_at" ], name: "idx_namespaces_parent_updated"
      t.index [ "parent_id" ], name: "idx_namespaces_parent"
      t.index [ "path" ], name: "idx_namespaces_path"
    end
  end
end
