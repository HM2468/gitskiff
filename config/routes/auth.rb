  # OAuth 2.1 authorization server: authorize / token / revoke.
  # Applications are not managed through Doorkeeper's admin pages; users see
  # and revoke their grants under profile settings.
  use_doorkeeper do
    skip_controllers :applications, :authorized_applications
  end

  # Discovery for AI agents: authorization server metadata (RFC 8414), API
  # protected resource metadata (RFC 9728), dynamic client registration (RFC 7591)
  get  '/.well-known/oauth-authorization-server',        to: 'oauth_metadata#authorization_server', as: :oauth_authorization_server_metadata
  get  '/.well-known/oauth-protected-resource/api/v2',   to: 'oauth_metadata#protected_resource',   as: :oauth_api_resource_metadata
  post '/oauth/register',                                to: 'oauth_registrations#create',          as: :oauth_registration

  # Devise
  devise_for :users, path: '', path_names: {
    sign_in: 'login',
    sign_out: 'logout',
    sign_up: 'signup',
    confirmation: 'verification'
  }, controllers: {
    registrations: 'users/registrations',
    sessions: 'users/sessions',
    confirmations: 'users/confirmations',
    passwords: 'users/passwords'
  }
