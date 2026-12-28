# frozen_string_literal: true

class CreateTeamTemplates < ActiveRecord::Migration[8.1]
  def change
    create_table "team_templates" do |t|
      t.text "content", default: "", null: false
      t.datetime "created_at", null: false
      t.bigint "created_by_id"
      t.string "kind", null: false
      t.bigint "team_id", null: false
      t.bigint "ticket_type_id"
      t.datetime "updated_at", null: false
      t.bigint "updated_by_id"
      t.index [ "team_id", "kind" ], name: "idx_team_templates_kind", unique: true, where: "(ticket_type_id IS NULL)"
      t.index [ "team_id", "ticket_type_id" ], name: "idx_team_templates_ticket_type", unique: true, where: "(ticket_type_id IS NOT NULL)"
      t.index [ "ticket_type_id" ], name: "index_team_templates_on_ticket_type_id"
      t.check_constraint "(kind::text = 'ticket'::text) = (ticket_type_id IS NOT NULL)", name: "chk_team_templates_ticket_type"
    end
  end
end
