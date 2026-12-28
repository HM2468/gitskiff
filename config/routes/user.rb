scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::USER do
  get 'workspaces', to: 'users/home#teams', as: :user_workspaces

  # Other personal pages keep their existing home URLs.
  scope 'home' do
    get '/', to: redirect('/%{namespace}/workspaces')
    get 'teams', to: redirect('/%{namespace}/workspaces')
    get   'repos',          to: 'users/home#repos',          as: :user_home_repos
    get   'pull_requests',  to: 'users/home#pull_requests',  as: :user_home_pull_requests
    get   'tickets',        to: 'users/home#tickets',        as: :user_home_tickets
    get   'settings',       to: 'users/home#settings',       as: :user_home_settings
    get   'api_docs',       to: 'documentation#api_docs'
    get   'manual(/:doc)',  to: 'documentation#manual'

    scope 'inbox' do
      get   '/',            to: 'users/inbox#index',              as: :user_inbox
      get   'recent',       to: 'users/inbox#recent',             as: :user_inbox_recent
      patch 'mark_read',    to: 'users/inbox#mark_read',          as: :user_inbox_mark_read
      patch ':id/mute',     to: 'users/inbox#mute',               as: :user_inbox_mute
      get   ':id',          to: 'users/inbox#show',               as: :user_inbox_item
    end
  end

  # Legacy /:username/dashboard/* links
  get 'dashboard(/*rest)', to: redirect { |params, _|
    rest = params[:rest].to_s.sub(%r{\Anotifications(?=/|\z)}, 'inbox')
    rest.blank? || rest == 'teams' ? "/#{params[:namespace]}/workspaces" : "/#{params[:namespace]}/home/#{rest}"
  }

  # Profile management under /:namespace/settings/*
  scope 'settings' do
    get     '/',                   to: 'users/profiles#account_information', as: :profile_account
    get     'emails',              to: 'users/profiles#emails',              as: :profile_emails
    post    'emails',              to: 'users/profiles#create_email',        as: :profile_create_email
    put     'emails/:id/:role',    to: 'users/profiles#update_email_role',   as: :profile_update_email_role
    post    'emails/:id/resend',   to: 'users/profiles#resend_email',        as: :profile_resend_email
    delete  'emails/:id',          to: 'users/profiles#destroy_email',       as: :profile_destroy_email
    post    'upload_avatar',       to: 'users/profiles#upload_avatar',       as: :profile_upload_avatar
    put     'update',              to: 'users/profiles#update',              as: :profile_update
    put     'update_username',     to: 'users/profiles#update_username',     as: :profile_update_username
    get     'notifications',       to: 'users/notification_settings#show',   as: :profile_notifications
    patch   'notifications',       to: 'users/notification_settings#update', as: :profile_update_notifications
    delete  'notifications',       to: 'users/notification_settings#reset',  as: :profile_reset_notifications
    get     'password',            to: 'users/profiles#password',            as: :profile_password
    put     'password',            to: 'users/profiles#update_password',     as: :profile_update_password
    get     'keys',                to: 'users/keys#index',                   as: :profile_keys
    get     'mcp',                 to: 'users/profiles#mcp',                 as: :profile_mcp
    get     'mcp/clients',         to: 'users/profiles#mcp_clients',         as: :profile_mcp_clients
    post    'keys',                to: 'users/keys#create',                  as: :profile_create_key
    put     'keys/:id',            to: 'users/keys#update',                  as: :profile_update_key
    delete  'keys/:id',            to: 'users/keys#destroy',                 as: :profile_destroy_key
    get     'access_tokens',       to: 'users/access_tokens#index',          as: :profile_access_tokens
    get     'access_tokens/new',   to: 'users/access_tokens#new',            as: :profile_new_access_token
    post    'access_tokens',       to: 'users/access_tokens#create',         as: :profile_create_access_token
    delete  'access_tokens/:id',   to: 'users/access_tokens#destroy',        as: :profile_revoke_access_token
    # The merged applications page: managed (owned) OAuth applications above,
    # authorized third-party applications below. Create / edit are full pages —
    # the form (scope matrix + logo upload) is too tall for a dialog.
    get     'applications',                          to: 'users/authorized_applications#index',     as: :profile_authorized_applications
    get     'oauth_applications',                    to: redirect('/%{namespace}/settings/applications', status: 302)
    delete  'applications/:id',                      to: 'users/authorized_applications#destroy',   as: :profile_revoke_authorized_application
    get     'oauth_applications/new',                to: 'users/oauth_applications#new',            as: :profile_new_oauth_application
    post    'oauth_applications/upload_logo',        to: 'users/oauth_applications#upload_logo',    as: :profile_upload_oauth_application_logo
    post    'oauth_applications',                    to: 'users/oauth_applications#create',         as: :profile_create_oauth_application
    get     'oauth_applications/:id/edit',           to: 'users/oauth_applications#edit',           as: :profile_edit_oauth_application
    put     'oauth_applications/:id',                to: 'users/oauth_applications#update',         as: :profile_update_oauth_application
    post    'oauth_applications/:id/rotate_secret',  to: 'users/oauth_applications#rotate_secret',  as: :profile_rotate_oauth_application_secret
    delete  'oauth_applications/:id',                to: 'users/oauth_applications#destroy',        as: :profile_delete_oauth_application
  end
end
