# frozen_string_literal: true

class CreateLabelPullRequestRefs < ActiveRecord::Migration[8.1]
  def change
    create_table "label_pull_request_refs", id: :serial, comment: "Pull request - label mappings" do |t|
      t.datetime "created_at", precision: nil
      t.integer "label_id", null: false
      t.integer "pull_request_id", null: false
      t.datetime "updated_at", precision: nil
      t.index [ "label_id" ], name: "idx_label_pr_label_id"
      t.index [ "pull_request_id", "label_id" ], name: "uq_label_pr_pr_label_id", unique: true
    end
  end
end
