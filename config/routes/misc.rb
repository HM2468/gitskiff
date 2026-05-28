root to: 'home#index'

  # k8s health check
  get '/healthz', to: proc { [ 200, {}, [ 'OK' ] ] }

  unauthenticated do
    get '/index', to: 'home#index', as: :index
  end

  authenticated :user do
    get '/dashboard',               to: 'home#dashboard',          as: :dashboard
    get '/dashboard/events',        to: 'events#index'
    get '/dashboard/repos',         to: 'repos#index'
    get '/dashboard/pull_requests', to: 'pull_requests#index', as: :dashboard_pull_requests
    get '/dashboard/tickets',       to: 'tickets#index'
    get '/dashboard/teams',         to: 'teams#index'
  end

  get '/500', to: 'home#error_500'
  get '/404', to: 'home#error_404'
  get '/403', to: 'home#error_403'
  get '/401', to: 'home#error_401'
  get '/400', to: 'home#error_400'

  get  '/images/*filepath',       to: 'images#download',  format: false
  get  '/login/account-confirm',  to: 'profiles#account_confirm'

  post 'preview/markdown'        => 'preview#markdown',     as: :markdown_preview
  post 'preview/editor'          => 'preview#editor',       as: :editor_preview

  post 'uploads/stage'           => 'uploads#stage',        as: :stage_upload

  resources :keys, only: [ :create, :show, :destroy ]
  patch '/locale', to: 'locales#update', as: :update_locale
