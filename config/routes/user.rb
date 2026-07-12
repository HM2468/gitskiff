scope ':namespace', constraints: Gitskiff::NamespaceRouteConstraint::ANY do
  # User-only routes
  scope constraints: Gitskiff::NamespaceRouteConstraint::USER do
    get     'dashboard',             to: 'personal_home#show',            as: :personal_home
    get     'account',               to: 'profiles#account_information',  as: :profile_account
    get     'emails',                to: 'profiles#emails',               as: :profile_emails
    post    'emails',                to: 'profiles#create_email',         as: :profile_create_email
    put     'emails/:id/:role',      to: 'profiles#update_email_role',    as: :profile_update_email_role
    post    'emails/:id/resend',     to: 'profiles#resend_email',         as: :profile_resend_email
    delete  'emails/:id',            to: 'profiles#destroy_email',        as: :profile_destroy_email
    post    'upload_avatar',         to: 'profiles#upload_avatar',        as: :profile_upload_avatar
    put     'update',                to: 'profiles#update',          as: :profile_update
    put     'update_username',       to: 'profiles#update_username', as: :profile_update_username
    get     'notifications',         to: 'profiles#notifications',   as: :profile_notifications
    get     'password',              to: 'profiles#password',        as: :profile_password
    get     'keys',                  to: 'keys#index',               as: :profile_keys
    post    'keys',                  to: 'keys#create',              as: :profile_create_key
    put     'keys/:id',              to: 'keys#update',              as: :profile_update_key
    delete  'keys/:id',              to: 'keys#destroy',             as: :profile_destroy_key
  end
end
