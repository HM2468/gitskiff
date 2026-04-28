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
