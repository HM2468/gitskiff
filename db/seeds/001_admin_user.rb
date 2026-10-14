# Idempotent: creates the super-admin account unless one already exists.
#
# Usage:
#   bin/rails db:seed
#   bin/rails seeder:init_admin_user
#   bin/rails runner db/seeds/001_admin_user.rb
#
# ENV:
#   DEFAULT_ADMIN_PASSWORD  required — set in .env (docker/.env for the stack);
#                           change it after the first login
#   ADMIN_USERNAME          default "administrator"
#   ADMIN_EMAIL             default "admin@gitskiff.com"

puts '==> Seeding admin user...'

super_admin = User::ADMINS[:SUPER_ADMIN]
username    = ENV['ADMIN_USERNAME'].presence&.strip || 'administrator'
email       = ENV['ADMIN_EMAIL'].presence&.strip || 'admin@gitskiff.com'
password    = ENV['DEFAULT_ADMIN_PASSWORD'].presence

if User.where('role & ? = ?', super_admin, super_admin).exists?
  puts '    skipped (a super admin already exists)'
elsif password.nil?
  # Skip rather than raise, so db:seed still loads the other seeds
  puts '    SKIPPED: DEFAULT_ADMIN_PASSWORD is not set (.env / docker/.env) — no admin account created'
elsif User.where('LOWER(username) = ? OR LOWER(email) = ?', username.downcase, email.downcase).exists?
  puts "    skipped (username #{username} or email #{email} is taken by a non-admin user)"
else
  # The primary email record is created by User#create_primary_email_record.
  # Created unconfirmed and confirmed with update_columns: confirming through
  # callbacks would publish an "email bound" notification.
  user = User.new(username:, email:, name: 'Administrator', password:,
                  role: super_admin, admin: true)
  user.skip_confirmation_notification!
  user.save!

  now = Time.current
  user.update_columns(confirmed_at: now)
  user.emails.update_all(state: Email.states[:active], confirmed_at: now)

  puts "    created #{username} <#{email}>, password from DEFAULT_ADMIN_PASSWORD — change it after the first login"
end
