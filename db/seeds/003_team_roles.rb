# Seeds / backfills the six shared system TeamRoles (team_id IS NULL).
# Every team uses these rows; only custom roles are team-owned.
#
# permissions_1 / permissions_2 / repo_access_level are sourced from
# TeamBuiltinRoles#builtin_roles and written here as literals so this seed has
# no runtime dependency on the rule-computation logic. Owner and Manager
# include CI/CD settings (bit 49). A role holds ONE repository role
# (repo_access_level: Repo Owner 50 … Repo Viewer 10, No access 0); the low 32
# bits of permissions_2 (the former repository bits) stay zero.
# test/services/cicd/configuration_test.rb pins these literals to the computed roles.
#
# Usage:
#   rails runner db/seeds/003_team_roles.rb

puts "==> Seeding shared system TeamRoles..."

BUILTIN_ROLES = [
  { ident: 'owner',      name: 'Owner',
    permissions_1: 274876859391,         permissions_2: 1124933539201024,
    repo_access_level: 50,
    description: 'Has all permissions within the team. There is only one Owner per team.' },
  { ident: 'manager',    name: 'Manager',
    permissions_1: 274876859391,         permissions_2: 1124864819724288,
    repo_access_level: 40,
    description: 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.' },
  { ident: 'maintainer', name: 'Maintainer',
    permissions_1: 274876858879,         permissions_2: 4294967296,
    repo_access_level: 30,
    description: "Review authority over the team's repositories: edit and close other members' pull requests, delete their comments, edit every knowledge base document and release. No repository settings or team management." },
  { ident: 'developer',  name: 'Developer',
    permissions_1: 274876858879,         permissions_2: 4294967296,
    repo_access_level: 20,
    description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.' },
  { ident: 'member',     name: 'Member',
    permissions_1: 55028220031,          permissions_2: 4294967296,
    repo_access_level: 10,
    description: 'Read/write access to documents and tickets. Read-only access to all repositories.' },
  { ident: 'contractor', name: 'Contractor',
    permissions_1: 18288214049,          permissions_2: 0,
    repo_access_level: 0,
    description: 'Read-only access to documents and tickets. No repository access.' }
].freeze

conn = ActiveRecord::Base.connection

BUILTIN_ROLES.each do |role|
  conn.execute(<<~SQL)
    INSERT INTO team_roles (team_id, ident, name, description, permissions_1, permissions_2, repo_access_level, system_default, created_at, updated_at)
    VALUES (
      NULL, #{conn.quote(role[:ident])}, #{conn.quote(role[:name])}, #{conn.quote(role[:description])},
      #{role[:permissions_1]}, #{role[:permissions_2]}, #{role[:repo_access_level]},
      TRUE, NOW(), NOW()
    )
    ON CONFLICT (ident) WHERE team_id IS NULL DO UPDATE SET
      name              = EXCLUDED.name,
      description       = EXCLUDED.description,
      permissions_1     = EXCLUDED.permissions_1,
      permissions_2     = EXCLUDED.permissions_2,
      repo_access_level = EXCLUDED.repo_access_level,
      system_default    = TRUE,
      updated_at        = NOW()
  SQL
end

puts "    upserted: #{BUILTIN_ROLES.size}"
puts "==> TeamRole seed complete."
