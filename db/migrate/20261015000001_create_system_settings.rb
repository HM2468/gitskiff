# frozen_string_literal: true

# Instance-wide settings changed at runtime from the admin panel. One row per
# SystemSetting::Registry section; value holds its switch ("enabled") and
# config keys, keys ending in _secret encrypted. config/settings.yml supplies
# the defaults.
class CreateSystemSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :system_settings do |t|
      t.string :key, limit: 64, null: false
      t.jsonb :value, null: false, default: {}
      t.timestamps
    end
    add_index :system_settings, :key, unique: true
  end
end
