scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::USER do
  # User dashboard routes — /:username/dashboard/*
  scope 'dashboard' do
    get '/',              to: 'user_dashboard#notifications', as: :user_dashboard
    get 'notifications',  to: 'user_dashboard#notifications', as: :user_dashboard_notifications
    get 'teams',          to: 'user_dashboard#teams',         as: :user_dashboard_teams
    get 'repos',          to: 'user_dashboard#repos',         as: :user_dashboard_repos
    get 'pull_requests',  to: 'user_dashboard#pull_requests', as: :user_dashboard_pull_requests
    get 'tickets',        to: 'user_dashboard#tickets',       as: :user_dashboard_tickets
    get 'settings',       to: 'user_dashboard#settings',      as: :user_dashboard_settings
  end

  # Profile management under /:namespace/settings/*
  scope 'settings' do
    get     '/',                   to: 'profiles#account_information', as: :profile_account
    get     'emails',              to: 'profiles#emails',              as: :profile_emails
    post    'emails',              to: 'profiles#create_email',        as: :profile_create_email
    put     'emails/:id/:role',    to: 'profiles#update_email_role',   as: :profile_update_email_role
    post    'emails/:id/resend',   to: 'profiles#resend_email',        as: :profile_resend_email
    delete  'emails/:id',          to: 'profiles#destroy_email',       as: :profile_destroy_email
    post    'upload_avatar',       to: 'profiles#upload_avatar',       as: :profile_upload_avatar
    put     'update',              to: 'profiles#update',              as: :profile_update
    put     'update_username',     to: 'profiles#update_username',     as: :profile_update_username
    get     'notifications',       to: 'profiles#notifications',       as: :profile_notifications
    get     'password',            to: 'profiles#password',            as: :profile_password
    get     'keys',                to: 'keys#index',                   as: :profile_keys
    get     'initial_branch',      to: 'profiles#initial_branch',      as: :profile_initial_branch
    post    'keys',                to: 'keys#create',                  as: :profile_create_key
    put     'keys/:id',            to: 'keys#update',                  as: :profile_update_key
    delete  'keys/:id',            to: 'keys#destroy',                 as: :profile_destroy_key
  end
end
