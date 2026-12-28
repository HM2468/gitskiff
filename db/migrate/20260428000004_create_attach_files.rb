# frozen_string_literal: true

class CreateAttachFiles < ActiveRecord::Migration[8.1]
  def change
    create_table "attach_files", id: :serial, comment: "Attachments" do |t|
      t.integer "attachable_id"
      t.string "attachable_type"
      t.datetime "created_at", precision: nil
      t.integer "download_count"
      t.string "ext"
      t.string "name"
      t.integer "node_id", default: 0, null: false
      t.string "remote_file_name", default: ""
      t.integer "repo_id", default: 0
      t.integer "size"
      t.integer "team_id", default: 0, null: false
      t.string "type"
      t.datetime "updated_at", precision: nil
      t.string "url"
      t.integer "user_id"
      t.string "version"
      t.index [ "attachable_id", "attachable_type" ], name: "idx_attach_id_type"
      t.index [ "node_id" ], name: "idx_attach_node_id"
      t.index [ "repo_id" ], name: "idx_attach_repo"
      t.index [ "team_id" ], name: "idx_attach_team"
    end
  end
end
