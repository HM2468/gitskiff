get ':user_id.gpg' => 'users#gpg_keys', as: 'user_gpg_keys', constraints: { user_id: Gitskiff::Regex.user_id_regex }
  get ':id.png'      => 'users#avatar',   as: 'user_avatar',   constraints: { id: Gitskiff::Regex.user_id_regex }
  get 'users/:id/detail' => 'users#detail', constraints: { id: Gitskiff::Regex.user_id_regex }

  resources :users, as: :user, constraints: { id: Gitskiff::Regex.user_id_regex }, only: [ :show ], path: '/' do
    member do
      get :events, to: redirect { |_, request| Gitskiff::Routes.url_helpers.root_path(request.query_parameters) }
      get :pull_requests
      get :tickets
      get :teams
      put :transfer_no_permission_tickets
      get :event_list
      get :last_push_event
      put :delete_last_push_event_cache
      get :repos
      get :codes
      get :stared_repos
      get :followers
      get :following
      get :watched
      get :labels
      post :add_tags
      delete :delete_tag
      get :contribution_calendar
      get :contribution_years
      get :contribution_timeline
      get :contribution_in_date
      post :follow
      post :unfollow
      get  :all_public_repos
      post :reorder_pinned_repos
      post :create_pinned_repos

      post 'pwdauth'      => 'pwd_auth#auth'
      get  'pwdauth'      => 'pwd_auth#auth'
      post 'pwdauth/send' => 'pwd_auth#send_page'
      get  'starred'      => 'users#stared_repos'
      get  'collections'  => 'users#star_collections'
      get  'collection_endorses' => 'users#star_collection_endorses'
      get  '/:star_collection_type/:star_collection_id' => 'users#star_collection_show',
           constraints: { star_collection_id: /\d+/, star_collection_type: /collections|collection_endorse/ },
           as: :star_collection
      get  'user_star_repos'

      post 'repos'    => 'repos#create'
      post '/fork_repo/:fork_repo_namespace' => 'repos#fork_repo',
           constraints: { fork_repo_namespace: Gitskiff::Regex.team_namespace_repo_path }
      post '/fork_code/:fork_code_id' => 'codes#fork_code',
           constraints: { fork_code_id: /[a-zA-Z0-9]+/ }
      put  'update_username' => 'profiles#update_username'
      post :set_overflow_tips
      scope module: :teams, as: :teams do
      end
    end
  end
