use_doorkeeper do
    controllers applications: 'oauth_applications'
    controllers authorizations: 'oauth_authorizations'
    controllers tokens: 'oauth_tokens'
  end

  get  'oauth/applications/:id/authorized_application' => 'oauth_applications#authorized_application', as: 'authorized_oauth_application'
  post 'oauth/applications/:id/update_logo'            => 'oauth_applications#update_logo',            as: 'update_logo_oauth_application'
  put  'oauth/applications/:id/update_secret'          => 'oauth_applications#update_secret',          as: 'update_secret_oauth_application'
  put  'oauth/applications/:id/revoke_access_tokens'   => 'oauth_applications#revoke_access_tokens',   as: 'revoke_access_tokens_oauth_application'
  delete 'oauth/applications/:id/revoke'               => 'oauth_applications#revoke',                 as: 'revoke_oauth_application'
  get  'oauth/intellij/complete'                       => 'oauth_intellij#complete',                   as: 'oauth_intellij_complete'
  get  'oauth/intellij/error'                          => 'oauth_intellij#error',                      as: 'oauth_intellij_error'

  # Devise
  devise_for :users, path: '', path_names: {
    sign_in: 'login',
    sign_out: 'logout',
    sign_up: 'signup',
    confirmation: 'verification'
  }, controllers: {
    registrations: :registrations,
    sessions: :sessions,
    confirmations: 'confirmations',
    passwords: 'passwords'
  }
