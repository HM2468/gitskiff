# Demo users: six regular accounts the demo tickets are assigned to.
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

# One personal access token per demo account (the super admin included), its
# raw value in tmp/pat_<user> for local tooling. Development only: the test
# database seeds from this very file and shares tmp/, and an install does not
# need demo credentials.
if Rails.env.development?
  puts '==> Seeding demo personal access tokens...'

  [ DemoSeed.admin, *DemoSeed.users.values ].compact.each do |user|
    result = Seeder::DemoPat.ensure!(user, notify: false, **Seeder::DemoPat.options)
    DemoSeed.log "#{result[:created] ? 'created' : 'kept'} a PAT for #{user.username} " \
                 "(#{Seeder::DemoPat.mask(result[:raw])})"
  end
end
