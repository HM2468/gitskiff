# Demo team, owned by the super admin, with the demo users as Members.
#
# Follows Teams::BaseService.create_team but skips Team::ManageJob: that job
# publishes system.team_created and adds a sample KB space this seed does not
# want. Its default labels are created here instead.

puts '==> Seeding demo team...'

admin = DemoSeed.admin
team  = DemoSeed.team

if team
  DemoSeed.log "skipped team (#{DemoSeed::TEAM_PATH} exists)"
else
  ActiveRecord::Base.transaction do
    team = Team.create!(
      name:        DemoSeed::TEAM_NAME,
      path:        DemoSeed::TEAM_PATH,
      owner_id:    admin.id,
      description: 'A sample team created on install. Its tickets, sprint and documents explain ' \
                   'the features they use; edit or delete them like your own.'
    )
    Teams::BaseService.create_team_namespace!(team, admin)
    Teams::BaseService.around_create_team(team, {}, admin)
    Teams::BaseService.create_team_owner!(admin, team)
    TicketStates::CreateTemplateService.new(team).create_type_states_template
    Label::DEFAULT_LABELS.each { |label| team.labels.find_or_create_by!(label) }
  end
  DemoSeed.log "created team #{DemoSeed::TEAM_PATH}"
end

# TeamMember publishes no event on create. Roles differ per member (see
# DemoSeed::ROLES); re-running re-asserts them, so a database seeded by an
# older version of this script converges without a rebuild.
DemoSeed::ROLES.each do |username, ident|
  user = DemoSeed.users[username]
  role_id = TeamRole.system(ident).id

  member = team.team_members.find_or_initialize_by(user_id: user.id)
  if member.new_record?
    member.role_id = role_id
    member.active = true
    member.save!
    DemoSeed.log "added #{username} as #{ident.capitalize}"
  elsif member.role_id != role_id
    member.update_columns(role_id:)
    DemoSeed.log "set #{username} to #{ident.capitalize} (role corrected)"
  end
end
