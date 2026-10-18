# Shared lookups for the demo seeds (db/seeds/demo/*.rb).
#
# The demo content gives a fresh install something to look at: one team
# owned by the super admin, three demo members, a running sprint with one
# ticket per type, and a few knowledge-base documents. Every item explains
# the feature it shows, so it doubles as an in-app tour.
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
      'demo-alice' => 'Alice',
      'demo-bob'   => 'Bob',
      'demo-carol' => 'Carol'
    }.freeze

    # username => team role. The integration-test base set (db/seeds/test.rb)
    # reuses these very users and roles: alice writes code, bob writes
    # tickets, carol is read-only.
    ROLES = {
      'demo-alice' => TeamRole::DEVELOPER,
      'demo-bob'   => TeamRole::MEMBER,
      'demo-carol' => TeamRole::CONTRACTOR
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
