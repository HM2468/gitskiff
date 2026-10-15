scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::USER do
  # User home routes — /:username/home/*; the home root is the inbox
  scope 'home' do
    get   '/',              to: 'inbox#index',              as: :user_home
    get   'teams',          to: 'user_home#teams',          as: :user_home_teams
    get   'repos',          to: 'user_home#repos',          as: :user_home_repos
    get   'pull_requests',  to: 'user_home#pull_requests',  as: :user_home_pull_requests
    get   'tickets',        to: 'user_home#tickets',        as: :user_home_tickets
    get   'settings',       to: 'user_home#settings',       as: :user_home_settings
    get   'api_docs',       to: 'user_home#api_docs',       as: :user_home_api_docs

    scope 'inbox' do
      get   'recent',       to: 'inbox#recent',             as: :user_inbox_recent
      patch 'mark_read',    to: 'inbox#mark_read',          as: :user_inbox_mark_read
      patch ':id/mute',     to: 'inbox#mute',               as: :user_inbox_mute
      get   ':id',          to: 'inbox#show',               as: :user_inbox_item
    end
  end

  # Legacy /:username/dashboard/* links
  get 'dashboard(/*rest)', to: redirect { |params, _|
    rest = params[:rest].to_s.delete_prefix('notifications')
    "/#{params[:namespace]}/home#{"/#{rest}" if rest.present?}"
  }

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
    get     'notifications',       to: 'notification_settings#show',   as: :profile_notifications
    patch   'notifications',       to: 'notification_settings#update', as: :profile_update_notifications
    delete  'notifications',       to: 'notification_settings#reset',  as: :profile_reset_notifications
    get     'password',            to: 'profiles#password',            as: :profile_password
    put     'password',            to: 'profiles#update_password',     as: :profile_update_password
    get     'keys',                to: 'keys#index',                   as: :profile_keys
    get     'initial_branch',      to: 'profiles#initial_branch',      as: :profile_initial_branch
    post    'keys',                to: 'keys#create',                  as: :profile_create_key
    put     'keys/:id',            to: 'keys#update',                  as: :profile_update_key
    delete  'keys/:id',            to: 'keys#destroy',                 as: :profile_destroy_key
    get     'access_tokens',       to: 'access_tokens#index',          as: :profile_access_tokens
    post    'access_tokens',       to: 'access_tokens#create',         as: :profile_create_access_token
    delete  'access_tokens/:id',   to: 'access_tokens#destroy',        as: :profile_revoke_access_token
    get     'applications',        to: 'authorized_applications#index',   as: :profile_authorized_applications
    delete  'applications/:id',    to: 'authorized_applications#destroy', as: :profile_revoke_authorized_application
  end
end
