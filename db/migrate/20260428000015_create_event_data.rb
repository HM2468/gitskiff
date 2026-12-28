# frozen_string_literal: true

class CreateEventData < ActiveRecord::Migration[8.1]
  def change
    create_table "event_data", id: :serial, comment: "Activity event data" do |t|
      t.datetime "created_at", precision: nil
      t.text "data"
      t.integer "event_id"
      t.datetime "updated_at", precision: nil
      t.index [ "event_id" ], name: "idx_event_data_event_id"
    end
  end
end
