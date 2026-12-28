# frozen_string_literal: true

class CreateTicketStates < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_states" do |t|
      t.string "color", limit: 16, default: "#8C92A4", null: false
      t.datetime "created_at", null: false
      t.string "icon", limit: 64, default: "state-open", null: false
      t.boolean "is_system", default: false, null: false
      t.string "phase", limit: 32, default: "open", null: false
      t.integer "serial"
      t.boolean "state_to_any", default: true, null: false
      t.bigint "ticket_state_set_id", null: false
      t.string "title", limit: 64
      t.string "title_i18n_key", limit: 128
      t.datetime "updated_at", null: false
      t.index [ "ticket_state_set_id" ], name: "idx_ticket_states_state_set"
    end
  end
end
