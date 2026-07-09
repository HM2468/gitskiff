USER_NAMESPACE_CONSTRAINT = lambda do |request|
  path = request.path.to_s.split('/')[1]
  current_user = request.env['warden']&.user(:user)
  path.present? && current_user&.username == path
end

# User management — /users/* and username utility endpoints.
get ':user_id.gpg' => 'users#gpg_keys', as: 'user_gpg_keys', constraints: { user_id: Gitskiff::Regex.user_id_regex }
get ':id.png' => 'users#avatar', as: 'user_avatar', constraints: { id: Gitskiff::Regex.user_id_regex }
get 'users/:id/detail' => 'users#detail', constraints: { id: Gitskiff::Regex.user_id_regex }

resource :profile, only: [ :show, :update ] do
  member do
    get :sshkeys
    get :notifications
    get :applications
    post :upload_avatar
    put :update_password
    get :account_information
  end

  resources :gpg_keys, only: [ :index, :create, :destroy ] do
    member do
      put :revoke
    end
  end
end

authenticated :user do
  root to: redirect { |_, request| "/#{request.env['warden'].user(:user).username}" }, as: :authenticated_root
  get '/dashboard', to: redirect { |_, request|
    target = "/#{request.env['warden'].user(:user).username}"
    request.query_string.present? ? "#{target}?#{request.query_string}" : target
  }, as: :dashboard

  get '/dashboard/events', to: 'events#index'
  get '/dashboard/repos', to: 'repos#index'
  get '/dashboard/pull_requests', to: 'pull_requests#index', as: :dashboard_pull_requests
  get '/dashboard/tickets', to: 'tickets#index'
  get '/dashboard/teams', to: 'teams#index'
end

# User namespace scope — /:user_namespace/*
scope ':user_namespace', constraints: USER_NAMESPACE_CONSTRAINT do
  get '/', to: 'personal_home#show', as: :personal_home
end

# Public user profile routes — /:username/*
resources :users, as: :user, constraints: { id: Gitskiff::Regex.user_id_regex }, only: [ :show ], path: '/' do
  member do
    get :events, to: redirect { |_, request| Gitskiff::Routes.url_helpers.root_path(request.query_parameters) }
    get :event_list
    get :contribution_calendar
    get :contribution_years
    put 'update_username' => 'profiles#update_username'
  end
end
