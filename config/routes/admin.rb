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
    resources :system_settings, only: %i[index update destroy], param: :key do
      # PATCH: sent by a formaction button inside the PATCH section form
      patch :test_mail, on: :collection
    end
  end

  mount Sidekiq::Web, at: '/admin/sidekiq', as: :sidekiq
end
