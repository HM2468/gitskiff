# frozen_string_literal: true

class CreateTicketViewSettings < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_view_settings" do |t|
      t.datetime "created_at", null: false
      t.boolean "hidden", default: false, null: false
      t.integer "sort", default: 0, null: false
      t.integer "team_id", null: false
      t.integer "ticket_view_id", null: false
      t.datetime "updated_at", null: false
      t.integer "user_id", null: false
      t.index [ "ticket_view_id" ], name: "idx_ticket_view_setting_view"
      t.index [ "user_id", "team_id" ], name: "idx_ticket_view_setting_user_team"
    end
  end
end
