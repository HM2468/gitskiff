# frozen_string_literal: true

class CreateDiffPositions < ActiveRecord::Migration[8.1]
  def change
    create_table "diff_positions", id: :serial, comment: "Diff position info for PR review comments" do |t|
      t.integer "author_id", null: false
      t.string "base_sha", limit: 40, null: false
      t.datetime "created_at", precision: nil
      t.text "diff_hunk"
      t.string "head_sha", limit: 40, null: false
      t.string "line_code", null: false
      t.integer "new_line"
      t.text "new_path", null: false
      t.integer "old_line"
      t.text "old_path", null: false
      t.text "original_backup", null: false
      t.integer "pull_request_id", null: false
      t.datetime "resolved_at", precision: nil
      t.boolean "resolved_state", default: false, null: false
      t.integer "resolved_user_id"
      t.string "start_line_code"
      t.integer "start_new_line"
      t.integer "start_old_line"
      t.string "start_sha", limit: 40, null: false
      t.datetime "updated_at", precision: nil
      t.index [ "author_id" ], name: "idx_diff_pos_author"
      t.index [ "pull_request_id" ], name: "idx_diff_pos_pr"
    end
  end
end
