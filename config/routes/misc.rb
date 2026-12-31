  # k8s health check
  get '/healthz', to: proc { [ 200, {}, [ 'OK' ] ] }

  get '/favicon.ico', to: proc {
    [ 200, { 'content-type' => 'image/x-icon' }, [ Rails.root.join('app/assets/images/favicon.ico').binread ] ]
  }

  unauthenticated do
    root to: 'home#index'
    get '/index', to: 'home#index', as: :index
  end

  get  '/images/*filepath',       to: 'images#download',  format: false
  get  '/login/account-confirm',  to: 'users/profiles#account_confirm'

  # One-click email unsubscribe (signed token, no login required)
  get  '/-/unsubscribe/:token',   to: 'notification_unsubscribes#show',   as: :notification_unsubscribe
  post '/-/unsubscribe/:token',   to: 'notification_unsubscribes#create'

  post 'preview/markdown'        => 'preview#markdown',     as: :markdown_preview
  post 'preview/editor'          => 'preview#editor',       as: :editor_preview

  post 'uploads/stage'           => 'uploads#stage',        as: :stage_upload
  post 'markdown_assets'         => 'markdown_assets#create', as: :markdown_assets
  post 'attachments'             => 'attachments#create',   as: :attachments

  patch '/locale', to: 'locales#update', as: :update_locale
  patch '/theme',  to: 'themes#update',  as: :update_theme
  resource :quick_navigation_menu, only: %i[show create], controller: 'quick_navigation_menu'

  get 'api_docs',      to: 'documentation#api_docs', as: :api_docs
  get 'manual(/:doc)', to: 'documentation#manual',   as: :manual

  # Global user profile (unified user detail entry)
  scope 'profile' do
    get ':username',                       to: 'users/public_profiles#show',                   as: :user_profile
    get ':username/events',                to: 'users/public_profiles#events',                 as: :user_profile_events
    get ':username/contribution_calendar', to: 'users/public_profiles#contribution_calendar',  as: :user_profile_contribution_calendar
    get ':username/contribution_years',    to: 'users/public_profiles#contribution_years',     as: :user_profile_contribution_years
  end

  scope 'namespaces' do
    get '/',                       to: 'namespaces#index',                   as: :namespaces_list
    get 'repos',                   to: 'namespaces#repos',                   as: :namespace_repos
    get ':available',              to: 'namespaces#available',               as: :namespace_available
    put ':id/update',              to: 'namespaces#update',                  as: :namespace_update
  end

  scope 'system' do
    get 'users', to: 'system#users', as: :system_users
  end
