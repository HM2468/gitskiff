# frozen_string_literal: true

class CreateLabelTicketRefs < ActiveRecord::Migration[8.1]
  def change
    create_table "label_ticket_refs", id: :serial, comment: "Issue - label mappings" do |t|
      t.datetime "created_at", precision: nil
      t.integer "label_id", null: false
      t.integer "ticket_id", null: false
      t.datetime "updated_at", precision: nil
    end
  end
end
