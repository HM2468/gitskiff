# frozen_string_literal: true

class CreateTicketSearches < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_searches, id: false do |t|
      t.integer :ticket_id, null: false, primary_key: true
      t.integer :team_id, null: false
      t.string :title, limit: 191, null: false, default: ''
      t.text :body, null: false, default: ''
      t.datetime :source_updated_at, null: false
      t.datetime :updated_at, null: false
      t.virtual :document, type: :tsvector, stored: true, as: <<~SQL.squish
        setweight(to_tsvector('english', title), 'A') ||
        setweight(to_tsvector('english', body), 'B')
      SQL
    end
    add_foreign_key :ticket_searches, :tickets, column: :ticket_id, on_delete: :cascade
    add_index :ticket_searches, :document, using: :gin
    add_index :ticket_searches, :team_id
  end
end
