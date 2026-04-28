Doorkeeper.configure do
  # Change the ORM that doorkeeper will use.
  # Currently supported options are :active_record, :mongoid2, :mongoid3,
  # :mongoid4, :mongo_mapper
  orm :active_record

  # This block will be called to check whether the resource owner is authenticated or not.
  resource_owner_authenticator do
    # fail "Please configure doorkeeper resource_owner_authenticator block located in #{__FILE__}"
    # Put your resource owner authentication logic here.
    # Example implementation:
    request_url = request.url.gsub(/git.gitskiff.net/, Gitskiff.config.gitskiff.host)
    current_user || redirect_to(new_user_session_path(redirect_to_url: request_url))
  end

  resource_owner_from_credentials do |routes|
    if params[:open_id].present? && params[:open_type].present? && server.client.application.try('provider_type') == 'third_party'
      login_bind =  case
                    when params[:open_type] === 'wechat_openid'
                      LoginBind.wechat.where(account: params[:open_id]).last
                    when params[:open_type] === 'wechat_unionid'
                      LoginBind.wechat.where(parent_id: params[:open_id]).last
                    end
      login_bind.try('user')
    else
      user = User.find_for_database_authentication(email: params[:username])
      if user && user.valid_for_authentication? { user.valid_password?(params[:password]) }
        user
      end
    end
  end

  # If you want to restrict access to the web interface for adding oauth authorized applications, you need to declare the block below.
  # admin_authenticator do
  #   # Put your admin authentication logic here.
  #   # Example implementation:
  #   Admin.find_by_id(session[:admin_id]) || redirect_to(new_admin_session_url)
  # end

  # Authorization Code expiration time (default 10 minutes).
  authorization_code_expires_in 10.minutes

  # Access token expiration time (default 2 hours).
  # If you want to disable expiration, set this to nil.
  access_token_expires_in nil

  custom_access_token_expires_in do |app|
    never_expire = Gitskiff.config.gitskiff.never_expired_app_ids.include?(app.id) if app.present?
    never_expire ? nil : 24.hours.to_i
  end

  # Assign a custom TTL for implicit grants.
  # custom_access_token_expires_in do |oauth_client|
  #  oauth_client.application.additional_settings.implicit_oauth_expiration
  # end

  # Use a custom class for generating the access token.
  # https://github.com/doorkeeper-gem/doorkeeper#custom-access-token-generator
  access_token_generator 'OauthAccessToken'

  # Reuse access token for the same resource owner within an application (disabled by default)
  # Rationale: https://github.com/doorkeeper-gem/doorkeeper/tickets/383
  # reuse_access_token

  # Ticket access tokens with refresh token (disabled by default)
  use_refresh_token

  # Provide support for an owner to be assigned to each registered application (disabled by default)
  # Optional parameter :confirmation => true (default false) if you want to enforce ownership of
  # a registered application
  # Note: you must also run the rails g doorkeeper:application_owner generator to provide the necessary support
  # enable_application_owner :confirmation => false

  # Define access token scopes for your provider
  # For more information go to
  # https://github.com/doorkeeper-gem/doorkeeper/wiki/Using-Scopes

  default_scopes  :user_info
  optional_scopes :repos, :pull_requests, :tickets, :notes, :keys, :hook, :groups, :gists, :teams, :emails,
                  :team_info, :projects, :members, :user_detail, :statistics, :attach_files, :doc_nodes

  # Change the way client credentials are retrieved from the request object.
  # By default it retrieves first from the `HTTP_AUTHORIZATION` header, then
  # falls back to the `:client_id` and `:client_secret` params from the `params` object.
  # Check out the wiki for more information on customization
  # client_credentials :from_basic, :from_params

  # Change the way access token is authenticated from the request object.
  # By default it retrieves first from the `HTTP_AUTHORIZATION` header, then
  # falls back to the `:access_token` or `:bearer_token` params from the `params` object.
  # Check out the wiki for more information on customization
  # access_token_methods :from_bearer_authorization, :from_access_token_param, :from_bearer_param

  # Change the native redirect uri for client apps
  # When clients register with the following redirect uri, they won't be redirected to any server and the authorization code will be displayed within the provider
  # The value can be any string. Use nil to disable this feature. When disabled, clients must provide a valid URL
  # (Similar behaviour: https://developers.google.com/accounts/docs/OAuth2InstalledApp#choosingredirecturi)
  #
  # native_redirect_uri 'urn:ietf:wg:oauth:2.0:oob'

  # Forces the usage of the HTTPS protocol in non-native redirect uris (enabled
  # by default in non-development environments). OAuth2 delegates security in
  # communication to the HTTPS protocol so it is wise to keep this enabled.
  #
  # force_ssl_in_redirect_uri !Rails.env.development?

  force_ssl_in_redirect_uri false
  # Specify what grant flows are enabled in array of Strings. The valid
  # strings and the flows they enable are:
  #
  # "authorization_code" => Authorization Code Grant Flow
  # "implicit"           => Implicit Grant Flow
  # "password"           => Resource Owner Password Credentials Grant Flow
  # "client_credentials" => Client Credentials Grant Flow
  #
  # If not specified, Doorkeeper enables authorization_code and
  # client_credentials.
  #
  # implicit and password grant flows have risks that you should understand
  # before enabling:
  #   http://tools.ietf.org/html/rfc6819#section-4.4.2
  #   http://tools.ietf.org/html/rfc6819#section-4.4.3
  #
  grant_flows %w[authorization_code client_credentials password]

  # Under some circumstances you might want to have applications auto-approved,
  # so that the user skips the authorization step.
  # For example if dealing with a trusted application.
  # skip_authorization do |resource_owner, client|
  #   client.superapp? or resource_owner.admin?
  # end

  # WWW-Authenticate Realm (default "Doorkeeper").
  # realm "Doorkeeper"
end

# patcher
module Doorkeeper
  module OAuth
    class PasswordAccessTokenRequest
      def validate_client
        credentials && client
      end
    end
  end

  module Helpers
    module Controller
      def get_safe_scopes(scopes)
        scopes = scopes.to_s.split unless scopes.is_a?(Array)

        unless authorized_applications?
          user            = respond_to?(:current_user) ? current_user : server.resource_owner
          personal_scopes = user.try(:personal_oauth_scopes)
          scopes          = scopes.map(&:to_s) & personal_scopes.map(&:to_s) if personal_scopes
        end

        scopes
      end

      def authorized_applications?
        [
          Settings.swagger[:client_id]
        ].compact.include?(params[:client_id])
      end
    end
  end
end
