# frozen_string_literal: true

class CreatePrBlocks < ActiveRecord::Migration[8.1]
  def change
    create_table "pr_blocks", id: :serial do |t|
      t.datetime "created_at", precision: nil, null: false
      t.integer "pull_request_id"
      t.integer "ref_pull_request_id"
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "pull_request_id" ], name: "idx_pr_blocks_pr"
      t.index [ "ref_pull_request_id" ], name: "idx_pr_blocks_ref_pull_request_id"
    end
  end
end
