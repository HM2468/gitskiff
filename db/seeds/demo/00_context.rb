# Shared lookups for the demo seeds (db/seeds/demo/*.rb).
#
# The demo content gives a fresh install something to look at: one team
# owned by demo-alice, six demo members covering every team role, a running
# sprint with one ticket per type, and a few knowledge-base documents. Every
# item explains the feature it shows, so it doubles as an in-app tour.
#
# The seventh demo account is the super admin (db/seeds/001_admin_user.rb,
# username "demo-admin" by default): it stays outside the demo team, so the
# team tells its story with regular members only.
#
# Everything lives inside DemoSeed::TEAM_PATH and is ordinary data: users
# edit or delete it like their own (the chore ticket lists the steps).
#
# The seeds never publish events (no inbox, email or webhook deliveries):
# records whose callbacks notify are written with skip_notify /
# update_columns instead.
#
# Run once on a new database by `seeder:install` (after db:migrate), or by hand:
#   bin/rails seeder:demo

unless defined?(DemoSeed)
  module DemoSeed
    TEAM_PATH = 'demo-team'
    TEAM_NAME = 'Demo Team'

    # username => display name
    USERS = {
      'demo-alice'   => 'Alice',
      'demo-bob'     => 'Bob',
      'demo-eve'     => 'Eve',
      'demo-carol'   => 'Carol',
      'demo-dave'    => 'Dave',
      'demo-jenkins' => 'Jenkins'
    }.freeze

    # username => team role. The integration-test base set (db/seeds/test.rb)
    # reuses these very users and roles: alice owns the team, bob manages it,
    # eve reviews its repositories, carol writes code, dave writes tickets,
    # jenkins is read-only.
    ROLES = {
      'demo-alice'   => TeamRole::OWNER,
      'demo-bob'     => TeamRole::MANAGER,
      'demo-eve'     => TeamRole::MAINTAINER,
      'demo-carol'   => TeamRole::DEVELOPER,
      'demo-dave'    => TeamRole::MEMBER,
      'demo-jenkins' => TeamRole::CONTRACTOR
    }.freeze

    module_function

    def admin
      super_admin = User::ADMINS[:SUPER_ADMIN]
      User.where('role & ? = ?', super_admin, super_admin).order(:id).first
    end

    def team
      Team.find_by(path: TEAM_PATH)
    end

    def users
      User.where(username: USERS.keys).index_by(&:username)
    end

    def log(message)
      puts "    #{message}"
    end
  end
end
