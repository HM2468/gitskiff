# Idempotent: creates the super-admin account unless one already exists.
#
# Usage:
#   bin/rails db:seed
#   bin/rails seeder:init_admin_user
#   bin/rails runner db/seeds/001_admin_user.rb
#
# ENV:
#   ADMIN_USERNAME  default "administrator"
#   ADMIN_EMAIL     default "admin@gitskiff.com"
#   ADMIN_PASSWORD  default: a random password, printed once

puts '==> Seeding admin user...'

super_admin = User::ADMINS[:SUPER_ADMIN]
username    = ENV['ADMIN_USERNAME'].presence&.strip || 'administrator'
email       = ENV['ADMIN_EMAIL'].presence&.strip || 'admin@gitskiff.com'

if User.where('role & ? = ?', super_admin, super_admin).exists?
  puts '    skipped (a super admin already exists)'
elsif User.where('LOWER(username) = ? OR LOWER(email) = ?', username.downcase, email.downcase).exists?
  puts "    skipped (username #{username} or email #{email} is taken by a non-admin user)"
else
  password = ENV['ADMIN_PASSWORD'].presence || SecureRandom.base58(16)

  # The primary email record is created by User#create_primary_email_record;
  # confirmed_at makes it active.
  User.create!(
    username:,
    email:,
    name:         'Administrator',
    password:,
    confirmed_at: Time.current,
    role:         super_admin,
    admin:        true
  )

  puts "    created #{username} <#{email}>"
  puts "    password: #{password}  (change it after the first login)" if ENV['ADMIN_PASSWORD'].blank?
end
