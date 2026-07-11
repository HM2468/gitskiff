# Team management — /teams/*

scope 'teams' do
  get  'new',            to: 'teams#new',            as: :new_teams
  post '/',              to: 'teams#create',          as: :teams
  get  'possible_names', to: 'teams#possible_names',  as: :possible_names_teams
end

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # Team-only routes
  scope constraints: Gitskiff::NamespaceRouteConstraint::TEAM do
    get  'dashboard', to: 'teams#show', as: :team_dashboard
    get  'members/:username', to: 'team_members#show', as: :team_member
    get  'members/:username/events', to: 'team_members#events', as: :team_member_events
    get  'members/:username/contribution_calendar', to: 'team_members#contribution_calendar', as: :team_member_contribution_calendar
    get  'members/:username/contribution_years', to: 'team_members#contribution_years', as: :team_member_contribution_years
    post 'members/exit', to: 'teams#exit_team', as: :team_exit_member
  end
end
