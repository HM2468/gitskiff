# frozen_string_literal: true

# Instance-wide settings changed at runtime from the admin panel (e.g. whether
# self sign-up is open); config/settings.yml supplies the defaults
class CreateSystemSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :system_settings do |t|
      t.string :key, limit: 64, null: false
      t.jsonb :value
      t.timestamps
    end
    add_index :system_settings, :key, unique: true
  end
end
