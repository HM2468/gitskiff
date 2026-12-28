# frozen_string_literal: true

class CreateTicketViews < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_views" do |t|
      t.datetime "created_at", null: false
      t.integer "creator_id", null: false
      t.integer "custom_field_id", default: 0
      t.string "display_type"
      t.string "mode"
      t.string "sort_direction"
      t.string "sort_field"
      t.integer "team_id", null: false
      t.string "title", null: false
      t.integer "type_category", default: 0, null: false
      t.datetime "updated_at", null: false
      t.string "visibility", default: "private", null: false
      t.index [ "creator_id" ], name: "idx_ticket_views_creator"
      t.index [ "team_id", "type_category", "visibility" ], name: "idx_ticket_views_team_cat_visibility"
    end
  end
end
