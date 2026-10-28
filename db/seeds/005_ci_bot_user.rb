# Idempotent: creates the CI bot account unless it already exists.
#
# Usage:
#   bin/rails db:seed
#   bin/rails runner db/seeds/005_ci_bot_user.rb
#
# The account CI systems act as when they call Gitskiff (git checkout,
# result reports). Nobody signs in with it: the password is random and never
# shown; an administrator gives it access by adding it to a team or repo and
# creating a personal access token for it. bin/rails ci:seed does both for
# the local Jenkins of bin/dev --ci (lib/tasks/ci_seed.rake).

puts '==> Seeding CI bot user...'

username = 'jenkins-ci'
email    = "#{username}@#{Settings.gitskiff.host}"

# Never raises: a taken name (a user, team or namespace called jenkins-ci on
# an existing install) skips the bot rather than failing the install seeds
# that run after this file.
user = User.new(username:, email:, name: 'Jenkins CI', password: SecureRandom.hex(24),
                need_change_password: false)
if User.where('LOWER(username) = ?', username).exists?
  puts "    skipped (#{username} exists)"
elsif !user.valid?
  puts "    skipped (#{user.errors.full_messages.to_sentence})"
else
  # Confirmed with update_columns, like 001_admin_user.rb: confirming through
  # callbacks would publish an "email bound" notification.
  user.skip_confirmation_notification!
  user.save!

  now = Time.current
  user.update_columns(confirmed_at: now)
  user.emails.update_all(state: Email.states[:active], confirmed_at: now)

  puts "    created #{username} <#{email}>"
end
