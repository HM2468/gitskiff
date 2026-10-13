# frozen_string_literal: true

# Emoji reactions on comments / PRs / tickets were removed as a feature.
class DropReactions < ActiveRecord::Migration[8.1]
  def up
    drop_table :reactions
  end

  def down
    create_table :reactions, id: :serial do |t|
      t.integer :target_id
      t.string :target_type, limit: 50, default: 'Comment'
      t.string :text, limit: 20
      t.integer :user_id
      t.timestamps null: true, precision: nil
    end
    add_index :reactions, %i[target_id target_type], name: 'idx_reactions_tid_ttype'
    add_index :reactions, :user_id, name: 'idx_reactions_user'
  end
end
