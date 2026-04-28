namespace :admin do
    namespace :system do
      resources :users, constraints: { id: Gitskiff::Regex.user_id_regex } do
        member do
          put :send_email
          put :activation
          put :team_update
          put :block
          put :unblock
          post :clear_avatar
          put :reset_account_confirm
        end
        collection do
          put :reset_username_change
        end
      end
      resources :oauth, only: [ :index, :destroy ] do
        member do
          put :set_provider_type
        end
      end
      resources :team_oauths, only: [ :index, :new, :edit, :update, :create, :destroy, :show ]
      resources :map_search_blocks, only: [ :index, :new, :edit, :update, :create, :destroy ]

      resources :attach_files, only: [ :index, :create, :destroy ]
      resources :tickets, only: [ :index, :destroy ]
      resources :codes, only: [ :index, :destroy ] do
        collection do
          post :block_user
        end
      end
      resources :wiki, only: [ :index ]
      resource :resque, controller: 'resque', only: [ :show ]

      put '/release_namespace' => 'application#release_namespace'

      resources :repos, only: [ :index ] do
        collection do
          post :update_block
        end
      end
      constraints(::Constraints::RepoUrlConstrainer.new) do
        resources :repos, only: [ :show ], constraints: { id: Gitskiff::PathRegex.full_repo_route_regex } do
          scope module: :repos do
            resources :members, only: [ :edit, :update, :destroy ], constraints: { id: /[a-zA-Z.\/0-9_\-]+/, repo_id: Gitskiff::PathRegex.full_repo_route_regex }
          end
          member do
            post :recomm
            post :un_recomm
            post :set_private
          end
        end
      end
      resource :cache, controller: 'cache', only: [ :show ] do
        collection do
          post :evict
          post :evict_all
        end
      end
      resources :messages, controller: 'messages' do
      end
      resources :repo_tags, constraints: { id: /[^\/]+/ }, path: 'tags' do
        collection do
          get 'edit' => 'repo_tags#edit'
          get :sort
          post :resort
          get :get_children
        end
      end
      resources :repo_labels, only: [ :index, :update, :create, :destroy ] do
        collection do
          get :search_related_label
          get :label_synonyms
          get :self_repo_size
          post :update_block
          post :batch_operation
          post :check_synonym
        end
      end
      resource :logs, only: [ :show ]
      resources :jenkins_servers do
        member do
          get :jenkins_server_jobs
        end
      end
      resources :custom_templates, only: [ :index ] do
        collection do
          get :load_content
          put :update_value
        end
      end

      root to: 'users#index'
    end

    namespace :team do
      resources :teams, constraints: { id: /[a-zA-Z.\/0-9_\-]+/ } do
        get :new
        post :create
        member do
          put :block
          put :unblock
          post :clear_avatar
          post :destroy_team
          post :change_owner
          post :add_clues
          post :module_emanagement
        end
      end

      resources :education, only: [ :index ] do
        member do
          post :accept
          post :reject
        end
        collection do
          get :list
          post :remark
        end
      end

      resources :team_orders, only: [ :index, :edit, :update ] do
        member do
          post :paying
          post :update_account_at
          post :refuse_receipt
          post :add_work_order
          get :check_receipt
          get :info
          post :refund
          post :hedge
        end
      end
      resources :order_allocations, only: [ :index ] do
        collection do
          post :refresh
        end
      end
      resources :csv_export, only: [] do
        collection do
          get :export
          get :check_export
        end
      end
      resources :work_orders, controller: 'work_orders', only: [ :index, :new, :create ]
      resources :interviews, controller: 'interviews', only: [ :index, :new, :create ] do
        collection do
          get :history
        end
      end
      resources :upload_receipt_notify, only: [ :index ] do
        collection do
          put :setting
        end
      end
      resources :team_notices, only: [ :index, :update ]
      resource :team_upgrade_tip, only: [ :show, :create, :destroy ]
      resources :team_expiration, only: [ :index, :edit, :update ]
      root to: 'teams#index'
    end

    root to: 'application#welcome'
  end
