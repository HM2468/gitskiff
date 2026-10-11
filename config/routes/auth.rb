  # OAuth 2.1 authorization server: authorize / token / revoke.
  # Applications are not managed through Doorkeeper's admin pages; users see
  # and revoke their grants under profile settings.
  use_doorkeeper do
    skip_controllers :applications, :authorized_applications
  end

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
