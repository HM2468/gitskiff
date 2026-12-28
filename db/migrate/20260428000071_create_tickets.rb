# frozen_string_literal: true

class CreateTickets < ActiveRecord::Migration[8.1]
  def change
    create_table "tickets", id: :serial, comment: "Issues" do |t|
      t.integer "assignee_id", default: 0
      t.integer "author_id"
      t.integer "comment_count", default: 0
      t.datetime "created_at", precision: nil
      t.datetime "deleted_at"
      t.integer "depth", default: 0, null: false
      t.bigint "field_set_id", null: false
      t.string "ident", limit: 60
      t.integer "iid"
      t.integer "parent_id", default: 0
      t.integer "priority_id", default: 0
      t.integer "repo_id", default: 0
      t.integer "root_id", default: 0, null: false
      t.integer "sort", default: 0, null: false
      t.string "source", limit: 32
      t.integer "sprint_id"
      t.integer "state_id", default: 1
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil
      t.integer "updated_by_id"
      t.index [ "assignee_id" ], name: "idx_tickets_assignee"
      t.index [ "author_id", "updated_at" ], name: "idx_tickets_author_updated"
      t.index [ "created_at" ], name: "idx_tickets_created"
      t.index [ "deleted_at" ], name: "idx_tickets_deleted"
      t.index [ "field_set_id" ], name: "idx_tickets_field_set"
      t.index [ "ident" ], name: "idx_tickets_ident"
      t.index [ "parent_id" ], name: "idx_tickets_parent"
      t.index [ "repo_id", "created_at" ], name: "idx_tickets_repo_created"
      t.index [ "repo_id", "iid" ], name: "idx_tickets_repo_iid"
      t.index [ "repo_id", "state_id", "priority_id", "created_at" ], name: "idx_tickets_repo_state_id_priority_id_created"
      t.index [ "root_id", "sort" ], name: "idx_tickets_root_id_sort"
      t.index [ "source" ], name: "idx_tickets_source"
      t.index [ "sprint_id" ], name: "index_tickets_on_sprint_id"
      t.index [ "team_id", "created_at" ], name: "idx_tickets_team_created"
      t.index [ "team_id", "deleted_at" ], name: "idx_tickets_team_deleted"
      t.index [ "team_id", "id", "created_at" ], name: "idx_tickets_team_id_created"
      t.index [ "team_id", "repo_id", "created_at" ], name: "idx_tickets_team_repo_created"
      t.index [ "team_id", "sprint_id" ], name: "index_tickets_on_team_id_and_sprint_id"
      t.index [ "team_id", "state_id", "priority_id", "created_at" ], name: "idx_tickets_team_state_id_priority_id_created"
      t.index [ "team_id", "state_id", "repo_id", "created_at" ], name: "idx_tickets_team_state_id_repo_created"
    end
  end
end
