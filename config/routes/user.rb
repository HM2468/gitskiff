scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::USER do
  get 'workspaces', to: 'user_home#teams', as: :user_workspaces

  # Other personal pages keep their existing home URLs.
  scope 'home' do
    get '/', to: redirect('/%{namespace}/workspaces')
    get 'teams', to: redirect('/%{namespace}/workspaces')
    get   'repos',          to: 'user_home#repos',          as: :user_home_repos
    get   'pull_requests',  to: 'user_home#pull_requests',  as: :user_home_pull_requests
    get   'tickets',        to: 'user_home#tickets',        as: :user_home_tickets
    get   'settings',       to: 'user_home#settings',       as: :user_home_settings
    get   'api_docs',       to: 'documentation#api_docs'
    get   'manual(/:doc)',  to: 'documentation#manual'

    scope 'inbox' do
      get   '/',            to: 'inbox#index',              as: :user_inbox
      get   'recent',       to: 'inbox#recent',             as: :user_inbox_recent
      patch 'mark_read',    to: 'inbox#mark_read',          as: :user_inbox_mark_read
      patch ':id/mute',     to: 'inbox#mute',               as: :user_inbox_mute
      get   ':id',          to: 'inbox#show',               as: :user_inbox_item
    end
  end

  # Legacy /:username/dashboard/* links
  get 'dashboard(/*rest)', to: redirect { |params, _|
    rest = params[:rest].to_s.sub(%r{\Anotifications(?=/|\z)}, 'inbox')
    rest.blank? || rest == 'teams' ? "/#{params[:namespace]}/workspaces" : "/#{params[:namespace]}/home/#{rest}"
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
    get     'mcp',                 to: 'profiles#mcp',                 as: :profile_mcp
    get     'mcp/clients',         to: 'profiles#mcp_clients',         as: :profile_mcp_clients
    post    'keys',                to: 'keys#create',                  as: :profile_create_key
    put     'keys/:id',            to: 'keys#update',                  as: :profile_update_key
    delete  'keys/:id',            to: 'keys#destroy',                 as: :profile_destroy_key
    get     'access_tokens',       to: 'access_tokens#index',          as: :profile_access_tokens
    get     'access_tokens/new',   to: 'access_tokens#new',            as: :profile_new_access_token
    post    'access_tokens',       to: 'access_tokens#create',         as: :profile_create_access_token
    delete  'access_tokens/:id',   to: 'access_tokens#destroy',        as: :profile_revoke_access_token
    # The merged applications page: managed (owned) OAuth applications above,
    # authorized third-party applications below. Create / edit are full pages —
    # the form (scope matrix + logo upload) is too tall for a dialog.
    get     'applications',                          to: 'authorized_applications#index',     as: :profile_authorized_applications
    get     'oauth_applications',                    to: redirect('/%{namespace}/settings/applications', status: 302)
    delete  'applications/:id',                      to: 'authorized_applications#destroy',   as: :profile_revoke_authorized_application
    get     'oauth_applications/new',                to: 'oauth_applications#new',            as: :profile_new_oauth_application
    post    'oauth_applications/upload_logo',        to: 'oauth_applications#upload_logo',    as: :profile_upload_oauth_application_logo
    post    'oauth_applications',                    to: 'oauth_applications#create',         as: :profile_create_oauth_application
    get     'oauth_applications/:id/edit',           to: 'oauth_applications#edit',           as: :profile_edit_oauth_application
    put     'oauth_applications/:id',                to: 'oauth_applications#update',         as: :profile_update_oauth_application
    post    'oauth_applications/:id/rotate_secret',  to: 'oauth_applications#rotate_secret',  as: :profile_rotate_oauth_application_secret
    delete  'oauth_applications/:id',                to: 'oauth_applications#destroy',        as: :profile_delete_oauth_application
  end
end
