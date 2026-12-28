class CreateGitPushReceipts < ActiveRecord::Migration[8.1]
  def change
    create_table :git_push_receipts do |t|
      t.string :push_id, null: false
      t.string :gl_repository, null: false
      t.string :identifier
      t.text :raw_changes, null: false, default: ''
      t.jsonb :metadata, null: false, default: {}
      t.jsonb :baseline_oids, null: false, default: []
      t.string :status, null: false, default: 'prepared'
      t.integer :cursor, null: false, default: 0
      t.boolean :initialized, null: false, default: false
      t.datetime :enqueued_at
      t.datetime :processed_at
      t.text :last_error
      t.timestamps
    end
    add_index :git_push_receipts, :push_id, unique: true
    add_index :git_push_receipts, [ :status, :enqueued_at ]
    create_table :git_push_tasks do |t|
      t.references :git_push_receipt, null: false, foreign_key: true
      t.string :task_key, null: false
      t.jsonb :payload, null: false
      t.datetime :enqueued_at
      t.datetime :completed_at
      t.text :last_error
      t.timestamps
    end
    add_index :git_push_tasks, [ :git_push_receipt_id, :task_key ], unique: true, name: 'idx_git_push_tasks_key'
    add_index :git_push_tasks, [ :completed_at, :enqueued_at ]
  end
end
