# frozen_string_literal: true

class CreateRepoPushConfigs < ActiveRecord::Migration[8.1]
  def change
    create_table "repo_push_configs", id: :serial do |t|
      t.string "author_email_suffix", default: ""
      t.string "commit_message_regex", limit: 1024, default: ""
      t.datetime "created_at", precision: nil
      t.boolean "except_manager", default: false
      t.integer "max_file_size", default: 0
      t.integer "repo_id"
      t.boolean "require_author_email_registered", default: false
      t.boolean "restrict_author_email_suffix", default: false
      t.boolean "restrict_branch", default: false
      t.boolean "restrict_commit_message", default: false
      t.boolean "restrict_file_size", default: false
      t.boolean "restrict_push_own_commit", default: false
      t.boolean "restrict_submission_username", default: false
      t.datetime "updated_at", precision: nil
      t.index [ "repo_id" ], name: "idx_repo_push_cfg_repo"
    end
  end
end
