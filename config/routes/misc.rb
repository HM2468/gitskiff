root to: 'home#index'

  # k8s health check
  get '/healthz', to: proc { [ 200, {}, [ 'OK' ] ] }

  unauthenticated do
    get '/index', to: 'home#index', as: :index
  end

  authenticated :user do
    get '/dashboard', to: 'home#dashboard', as: :dashboard
    get '/dashboard/repos',         to: 'home#dashboard_repos'
    get '/dashboard/pull_requests', to: 'home#dashboard_pull_requests'
    get '/dashboard/tickets',       to: 'home#dashboard_tickets'
    get '/dashboard/teams',         to: 'home#dashboard_teams'
    get '/dashboard/events',        to: 'home#dashboard_events'
    get '/dashboard/repos_list',    to: 'home#dashboard_repos_list'
  end

  get '/500', to: 'home#error_500'
  get '/404', to: 'home#error_404'
  get '/403', to: 'home#error_403'
  get '/401', to: 'home#error_401'
  get '/400', to: 'home#error_400'

  get  '/images/*filepath',        to: 'images#download',  format: false
  get  '/login/account-confirm',  to: 'profiles#account_confirm'

  post 'm/markdown_preview'      => 'markdown_preview#index'
  get  'auto_complete_resources' => 'resources_mention#auto_complete_resources'
  get  'specify_resources'       => 'resources_mention#specify_resources'
  post 'check_user_captcha'      => 'application#check_user_captcha'

  get 'my_collections' => 'star_collections#my_collections'
  post '/star_collections/endorse/:id'   => 'star_collections#endorse',   as: :endorse_star_collection
  post '/star_collections/unendorse/:id' => 'star_collections#unendorse', as: :unendorse_star_collection

  resources :keys, only: [ :create, :show, :destroy ]

  patch '/locale', to: 'locales#update', as: :update_locale

  constraint = lambda { |request| request.env['warden'].authenticate? and request.env['warden'].user.sys_admin? }
  constraints constraint do
    mount Sidekiq::Web, at: '/admin/sidekiq', as: :sidekiq
  end
