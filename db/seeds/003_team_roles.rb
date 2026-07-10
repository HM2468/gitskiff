# Seeds / backfills built-in TeamRole definitions for every existing team.
#
# id formula: (team_id - 1) * 5 + role_index
#   owner=1, manager=2, developer=3, member=4, contractor=5
#
# permissions_1 / permissions_2 are sourced from TeamBuiltinRoles#builtin_roles
# and written here as literals so this seed has no runtime dependency on the
# rule-computation logic.
#
# Usage:
#   rails runner db/seeds/003_team_roles.rb

puts "==> Seeding built-in TeamRoles for all teams..."

# Canonical role definitions with fixed per-team id offsets.
# id = (team_id - 1) * 5 + INDEX
BUILTIN_ROLES = [
  { index: 1, ident: 'owner',      name: 'Owner',
    permissions_1: 9183851465783705599,  permissions_2: 274877776383,
    description: 'Has all permissions within the team. There is only one Owner per team.' },
  { index: 2, ident: 'manager',    name: 'Manager',
    permissions_1: 9179347866156335103,  permissions_2: 274877775999,
    description: 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.' },
  { index: 3, ident: 'developer',  name: 'Developer',
    permissions_1: 26662989524479,       permissions_2: 274739232768,
    description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.' },
  { index: 4, ident: 'member',     name: 'Member',
    permissions_1: 26456763942015,       permissions_2: 26601062400,
    description: 'Read/write access to documents and tickets. Read-only access to all repositories.' },
  { index: 5, ident: 'contractor', name: 'Contractor',
    permissions_1: 8858387489,           permissions_2: 8867020800,
    description: 'Read-only access to repositories, documents and tickets.' },
].freeze

conn = ActiveRecord::Base.connection
upserted_count = 0

Team.find_each do |team|
  BUILTIN_ROLES.each do |role|
    id = (team.id - 1) * 5 + role[:index]
    conn.execute(<<~SQL)
      INSERT INTO team_roles (id, team_id, ident, name, description, permissions_1, permissions_2, system_default, created_at, updated_at)
      VALUES (
        #{id}, #{team.id}, '#{role[:ident]}', '#{role[:name]}',
        '#{conn.quote_string(role[:description])}',
        #{role[:permissions_1]}, #{role[:permissions_2]},
        TRUE, NOW(), NOW()
      )
      ON CONFLICT (id) DO UPDATE SET
        name          = EXCLUDED.name,
        description   = EXCLUDED.description,
        permissions_1 = EXCLUDED.permissions_1,
        permissions_2 = EXCLUDED.permissions_2,
        system_default = TRUE,
        updated_at    = NOW()
    SQL

    upserted_count += 1
  end
end

puts "    upserted: #{upserted_count}"
puts "==> TeamRole seed complete."
