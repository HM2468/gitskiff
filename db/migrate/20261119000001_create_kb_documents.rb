# frozen_string_literal: true

class CreateKbDocuments < ActiveRecord::Migration[8.1]
  def change
    create_table :kb_documents do |t|
      t.bigint :team_id, null: false
      t.string :title, null: false, default: ''
      t.text :body, null: false, default: ''
      t.integer :lock_version, null: false, default: 0
      t.datetime :content_saved_at
      t.integer :creator_id
      t.integer :updated_by_id
      t.timestamps
      t.virtual :search_document, type: :tsvector, stored: true, as: <<~SQL.squish
        setweight(to_tsvector('english', title), 'A') ||
        setweight(to_tsvector('english', left(body, 262144)), 'B')
      SQL
    end
    add_index :kb_documents, :team_id
    add_index :kb_documents, :search_document, using: :gin
    add_foreign_key :kb_documents, :teams, on_delete: :cascade
  end
end
