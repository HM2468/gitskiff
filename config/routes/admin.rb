# The dashboard is open to anyone holding an admin panel bit; each panel
# controller checks its own bit (Admin::BaseController.panel)
admin_only = lambda { |request|
  request.env['warden'].authenticate? && request.env['warden'].user.admin_role?
}
sidekiq_admin_only = lambda { |request|
  request.env['warden'].authenticate? && request.env['warden'].user.admin_panel?(:sidekiq)
}

constraints admin_only do
  namespace :admin do
    root to: 'home#index'
    resources :users, except: :show do
      member do
        patch :block
        patch :activate
      end
    end
    resources :repos, only: %i[index show destroy] do
      member do
        patch :visibility
        patch :archive
        post :transfer
        post :backup
        post :restore
      end
    end
    resources :teams, only: :index do
      patch :owner, on: :member, action: :update_owner
      resource :avatar, only: :update, module: :teams
    end
    resources :system_settings, only: %i[index update destroy], param: :key do
      # PATCH: sent by a formaction button inside the PATCH section form
      patch :test_mail, on: :collection
    end
  end
end

constraints sidekiq_admin_only do
  get '/admin/sidekiq', to: 'admin/sidekiq#show', as: :sidekiq
  mount Sidekiq::Web, at: '/admin/sidekiq/console', as: :sidekiq_console
end
