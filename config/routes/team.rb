TEAM_NAMESPACE_CONSTRAINT = lambda do |request|
  path = request.path.to_s.split('/')[1]
  path.present? && Team.where(complete_path: path).or(Team.where(path: path)).exists?
end

# Team management — /teams/*
scope 'teams' do
  get  'new',            to: 'teams#new',            as: :new_teams
  post '/',              to: 'teams#create',          as: :teams
  get  'possible_names', to: 'teams#possible_names',  as: :possible_names_teams
end

# Team namespace scope — /:team_namespace/*
scope ':team_namespace', constraints: TEAM_NAMESPACE_CONSTRAINT do
  get '/', to: 'teams#show', as: :team_dashboard

  # Members
  post   'members/exit', to: 'teams#exit_team', as: :team_exit_member
end
