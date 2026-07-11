authenticated :user do
  root to: redirect { |_, request|
    "/#{request.env['warden'].user(:user).username}/dashboard"
  }, as: :authenticated_root
end

scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # User-only routes
  scope constraints: Gitskiff::NamespaceRouteConstraint::USER do
    get  'dashboard',             to: 'personal_home#show',       as: :personal_home
    get  'info',                  to: 'users#show',               as: :user
    put  'update_username',       to: 'profiles#update_username', as: :user_update_username
  end
end

resource :profile, only: [ :show, :update ] do
  member do
    get  :sshkeys
    get  :notifications
    get  :applications
    post :upload_avatar
    put  :update_password
    get  :account_information
  end

  resources :gpg_keys, only: [ :index, :create, :destroy ] do
    member do
      put :revoke
    end
  end
end
