team_dashboard_constraint = lambda do |request|
  path = request.path.to_s.split('/')[1]
  path.present? && Team.where(complete_path: path).or(Team.where(path: path)).exists?
end

resource :teams, only: [ :new, :create ] do
    collection do
      get 'possible_names' => 'teams#possible_names'
    end

    member do
      get :repos
      post 'exit_team/:id' => 'teams#exit_team',
           constraints: { id: /[a-zA-Z0-9_\-\.]+/ },
           as: :exit_team
    end
  end

  post ':id/teams', to: 'teams#create', as: :team

  get ':id', to: 'teams#show', as: :team_dashboard, constraints: team_dashboard_constraint
