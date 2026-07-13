# Team management — /teams/*

scope 'teams' do
  get  'new',            to: 'teams#new',            as: :new_teams
  post '/',              to: 'teams#create',          as: :teams
  get  'possible_names', to: 'teams#possible_names',  as: :possible_names_teams
end

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # Team-only routes
  scope constraints: Gitskiff::NamespaceRouteConstraint::TEAM do
    get  'dashboard',    to: 'teams#show',      as: :team_dashboard
    post 'members/exit', to: 'teams#exit_team', as: :team_exit_member
  end


end
