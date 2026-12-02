# Seeds / backfills the six shared system TeamRoles (team_id IS NULL).
# Every team uses these rows; only custom roles are team-owned.
#
# permissions_1 / permissions_2 are sourced from TeamBuiltinRoles#builtin_roles
# and written here as literals so this seed has no runtime dependency on the
# rule-computation logic. Owner and Manager include CI/CD settings (bit 49).
#
# Usage:
#   rails runner db/seeds/003_team_roles.rb

puts "==> Seeding shared system TeamRoles..."

BUILTIN_ROLES = [
  { ident: 'owner',      name: 'Owner',
    permissions_1: 274876859391,         permissions_2: 1124933572690431,
    description: 'Has all permissions within the team. There is only one Owner per team.' },
  { ident: 'manager',    name: 'Manager',
    permissions_1: 274876859391,         permissions_2: 1124864853213695,
    description: 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.' },
  { ident: 'maintainer', name: 'Maintainer',
    permissions_1: 274876858879,         permissions_2: 4295295019,
    description: 'Read/write access to all repositories and documents, plus review authority: may merge into protected branches (per branch protection), edit or close any pull request and manage branch protection rules. Cannot change other repository settings, manage members or perform team management operations.' },
  { ident: 'developer',  name: 'Developer',
    permissions_1: 274876858879,         permissions_2: 4295033323,
    description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.' },
  { ident: 'member',     name: 'Member',
    permissions_1: 55028220031,          permissions_2: 4295032833,
    description: 'Read/write access to documents and tickets. Read-only access to all repositories.' },
  { ident: 'contractor', name: 'Contractor',
    permissions_1: 18288214049,          permissions_2: 1,
    description: 'Read-only access to repositories, documents and tickets.' }
].freeze

conn = ActiveRecord::Base.connection

BUILTIN_ROLES.each do |role|
  conn.execute(<<~SQL)
    INSERT INTO team_roles (team_id, ident, name, description, permissions_1, permissions_2, system_default, created_at, updated_at)
    VALUES (
      NULL, #{conn.quote(role[:ident])}, #{conn.quote(role[:name])}, #{conn.quote(role[:description])},
      #{role[:permissions_1]}, #{role[:permissions_2]},
      TRUE, NOW(), NOW()
    )
    ON CONFLICT (ident) WHERE team_id IS NULL DO UPDATE SET
      name           = EXCLUDED.name,
      description    = EXCLUDED.description,
      permissions_1  = EXCLUDED.permissions_1,
      permissions_2  = EXCLUDED.permissions_2,
      system_default = TRUE,
      updated_at     = NOW()
  SQL
end

puts "    upserted: #{BUILTIN_ROLES.size}"
puts "==> TeamRole seed complete."
