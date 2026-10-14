super_admin_only = lambda { |request|
  request.env['warden'].authenticate? && request.env['warden'].user.super_admin?
}

constraints super_admin_only do
  namespace :admin do
    root to: 'home#index'
    resources :team_creators, only: %i[index create destroy]
  end

  mount Sidekiq::Web, at: '/admin/sidekiq', as: :sidekiq
end
