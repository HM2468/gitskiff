# Seeds / backfills built-in TeamRole definitions for every existing team.
#
# Behaviour (idempotent):
#   1. For each team, ensure all 5 builtin roles exist (by ident).
#      - If a role with the correct ident already exists, update its name /
#        description / rule columns to the canonical values.
#      - If a role is missing, create it.
#   2. The rule integer values are computed from TeamBuiltinRoles#builtin_roles
#      (the single source of truth), so this file never contains magic numbers.
#
# Usage:
#   rails runner db/seeds/team_roles.rb
#   # or as part of db:seed

puts "==> Seeding built-in TeamRoles for all teams..."

created_count = 0
updated_count = 0

# A temporary object that extends the module so we can call builtin_roles /
# compute_rule without an AR instance.
seeder = Object.new.tap { |o| o.extend(TeamBuiltinRoles) }
canonical_roles = seeder.builtin_roles  # array of attribute hashes

Team.find_each do |team|
  canonical_roles.each do |attrs|
    role = TeamRole.find_or_initialize_by(team_id: team.id, ident: attrs[:ident])
    # Always write canonical attributes so drift is corrected on re-run.
    role.assign_attributes(attrs.merge(system_default: true))
    if role.new_record?
      role.save!
      created_count += 1
    elsif role.changed?
      role.save!
      updated_count += 1
    end
  end
end

puts "    created: #{created_count}, updated: #{updated_count}"
puts "==> TeamRole seed complete."
