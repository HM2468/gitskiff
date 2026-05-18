super_admin_only = lambda { |request|
  request.env['warden'].authenticate? && request.env['warden'].user.super_admin?
}

constraints super_admin_only do
  namespace :admin do
    root to: 'system#show'
  end

  mount Sidekiq::Web, at: '/admin/sidekiq', as: :sidekiq
end

# Auth enforced by Admin::BaseController (login_required + require_super_admin)
namespace :admin do
  get 'minio', to: 'minio#show', as: :minio
end
