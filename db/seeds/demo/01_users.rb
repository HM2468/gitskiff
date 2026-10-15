# Demo users: three regular accounts the demo tickets are assigned to.
#
# Their password is User::INITIAL_PASSWORD; each must change it at the first
# sign-in (need_change_password). Emails use example.com, which never
# receives mail.

puts '==> Seeding demo users...'

DemoSeed::USERS.each do |username, name|
  if User.exists?(username:)
    DemoSeed.log "skipped #{username} (exists)"
    next
  end

  user = User.new(username:, name:, email: "#{username}@example.com",
                  password: User::INITIAL_PASSWORD, need_change_password: true)
  # Created unconfirmed and confirmed below with update_columns: confirming
  # through callbacks would mail an "email bound" notification
  user.skip_confirmation_notification!
  user.save!

  now = Time.current
  user.update_columns(confirmed_at: now)
  user.emails.update_all(state: Email.states[:active], confirmed_at: now)
  DemoSeed.log "created #{username}"
end
