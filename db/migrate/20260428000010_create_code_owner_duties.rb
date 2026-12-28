# frozen_string_literal: true

class CreateCodeOwnerDuties < ActiveRecord::Migration[8.1]
  def change
    create_table "code_owner_duties", id: :serial, comment: "Code owner duty assignments" do |t|
      t.string "commit_id"
      t.string "file_path"
      t.string "line_num"
      t.integer "pr_reviewer_id"
      t.string "rule_regex"
      t.index [ "pr_reviewer_id" ], name: "idx_code_duty_pr_reviewer_id"
    end
  end
end
