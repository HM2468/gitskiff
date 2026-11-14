class AddActivityProvenance < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :origin, :string, null: false, default: 'user'
    add_column :events, :source_key, :string
    add_index :events, :source_key, unique: true, where: 'source_key IS NOT NULL'

    # Business processing checkpoints, independent of contribution statistics.
    create_table :commit_message_receipts do |t|
      t.bigint :user_id, null: false
      t.bigint :team_id, null: false, default: 0
      t.string :commit_sha, null: false
      t.timestamps
    end
    add_index :commit_message_receipts, [ :user_id, :team_id, :commit_sha ], unique: true,
      name: 'idx_commit_message_receipts_source'
  end
end
