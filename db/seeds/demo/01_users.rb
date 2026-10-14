# Demo users: three regular accounts the demo tickets are assigned to.
#
# Their passwords are random and never shown — known passwords would be a
# backdoor on a real instance. To sign in as one, set a password from the
# console (there is no admin user page yet):
#   bin/rails runner "User.find_by!(username: 'demo-alice').update!(password: '...')"
# Emails use example.com, which never receives mail.

puts '==> Seeding demo users...'

DemoSeed::USERS.each do |username, name|
  if User.exists?(username:)
    DemoSeed.log "skipped #{username} (exists)"
    next
  end

  user = User.new(username:, name:, email: "#{username}@example.com",
                  password: SecureRandom.base58(24))
  # Created unconfirmed and confirmed below with update_columns: confirming
  # through callbacks would mail an "email bound" notification
  user.skip_confirmation_notification!
  user.save!

  now = Time.current
  user.update_columns(confirmed_at: now)
  user.emails.update_all(state: Email.states[:active], confirmed_at: now)
  DemoSeed.log "created #{username}"
end
