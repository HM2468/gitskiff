  # k8s health check
  get '/healthz', to: proc { [ 200, {}, [ 'OK' ] ] }

  unauthenticated do
    root to: 'home#index'
    get '/index', to: 'home#index', as: :index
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
