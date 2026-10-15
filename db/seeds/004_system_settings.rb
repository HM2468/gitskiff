# Seeds one system_settings row per SystemSetting::Registry section, so every
# hot-reloadable setting is listed in the table and on /admin/system_settings.
#
# Rows are created with an empty value ({}): a section or key without a stored
# value reads its default from config/settings.yml (and through it .env), so
# seeding changes no behaviour. Existing rows are never modified, so the seed
# is safe to run again after new sections are added to the registry.
#
# Usage:
#   rails runner db/seeds/004_system_settings.rb

puts "==> Seeding system settings..."

SystemSetting::Registry.keys.each do |key|
  setting = SystemSetting.find_or_create_by!(key:)
  puts "  #{key}: #{setting.previously_new_record? ? 'created' : 'exists'}"
end
