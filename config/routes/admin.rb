super_admin_only = lambda { |request|
  request.env['warden'].authenticate? && request.env['warden'].user.super_admin?
}

constraints super_admin_only do
  namespace :admin do
    root to: 'home#index'
    resources :users, except: :show do
      member do
        patch :block
        patch :activate
      end
    end
    resource :signup_setting, only: :update
  end

  mount Sidekiq::Web, at: '/admin/sidekiq', as: :sidekiq
end
