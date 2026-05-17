namespace :admin do
  namespace :system do
    get 'minio' => 'minio#show'
    post 'minio' => 'minio#update'
    get 'sidekiq' => 'sidekiq#show'
  end
  root to: 'system#show'
end
