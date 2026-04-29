# frozen_string_literal: true

class AddForeignKeys < ActiveRecord::Migration[8.1]
  def change
    add_foreign_key "branch_protection_exceptions", "branch_protection_policies", column: "policy_id"
    add_foreign_key "branch_protection_exceptions", "repos"
    add_foreign_key "branch_protection_policies", "repos"
    add_foreign_key "branch_protection_policies", "users", column: "created_by_id"
    add_foreign_key "branch_protection_policy_members", "branch_protection_policies", column: "policy_id"
    add_foreign_key "branch_protection_policy_members", "repos"
    add_foreign_key "branch_protection_policy_members", "users"
    add_foreign_key "branch_protection_targets", "branch_protection_policies", column: "policy_id"
    add_foreign_key "branch_protection_targets", "repos"
    add_foreign_key "personal_access_tokens", "users", on_delete: :cascade
    add_foreign_key "sprints", "teams"
    add_foreign_key "team_templates", "teams", on_delete: :cascade
    add_foreign_key "team_templates", "ticket_types", on_delete: :cascade
    add_foreign_key "teams", "ticket_priority_sets"
    add_foreign_key "teams", "ticket_state_sets"
    add_foreign_key "ticket_fields", "ticket_types", column: "ticket_field_set_id"
    add_foreign_key "ticket_priorities", "ticket_priority_sets"
    add_foreign_key "ticket_states", "ticket_state_sets"
    add_foreign_key "ticket_types", "ticket_priority_sets"
    add_foreign_key "ticket_types", "ticket_state_sets"
    add_foreign_key "tickets", "sprints"
    add_foreign_key "tickets", "ticket_types", column: "field_set_id"
    add_foreign_key "web_hooks", "users", column: "creator_id"
  end
end
