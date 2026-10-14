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

# TeamMember publishes no event on create
member_role_id = TeamRole.system(TeamRole::MEMBER).id
DemoSeed.users.each_value do |user|
  next if team.team_members.exists?(user_id: user.id)

  team.team_members.create!(user_id: user.id, role_id: member_role_id, active: true)
  DemoSeed.log "added #{user.username} as Member"
end
