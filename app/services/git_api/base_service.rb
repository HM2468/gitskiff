module GitApi
  class BaseService
    include PunditCan

    ValidationError = Class.new(StandardError)

    # 200
    STATUS_SUCCESS = 0

    # 401
    STATUS_UNAUTHORIZED = 1
    # 404
    STATUS_NOT_FOUND = 2
    # 500
    STATUS_INTERNAL_ERROR = 10
    # 404
    STATUS_ROUTE_ERROR = 9
    # 403
    STATUS_ACCESS_DENIED = 4
    # 400
    STATUS_BAD_REQUEST = 12
    # 451
    STATUS_REPO_INVISIBLE = 16
    # 301
    STATUS_REDIRECT = 31
    # raw File is locked
    STATUS_BLOCK_RAW = 41

    HTTP_STATUS_BY_RESULT = {
      STATUS_SUCCESS        => :ok,
      STATUS_UNAUTHORIZED   => :unauthorized,
      STATUS_NOT_FOUND      => :not_found,
      STATUS_INTERNAL_ERROR => :internal_server_error,
      STATUS_ROUTE_ERROR    => :not_found,
      STATUS_ACCESS_DENIED  => :forbidden,
      STATUS_BAD_REQUEST    => :bad_request,
      STATUS_REPO_INVISIBLE => :unavailable_for_legal_reasons,
      STATUS_REDIRECT       => :moved_permanently,
      STATUS_BLOCK_RAW      => :unavailable_for_legal_reasons
    }.freeze

    # Maps a GitApi::*Service result code to a Rails status symbol. Unknown
    # codes (custom error paths some services use, e.g. team policy blocks)
    # default to :forbidden, matching the old Grape code's fallback.
    def self.http_status_for(result_code)
      HTTP_STATUS_BY_RESULT.fetch(result_code, :forbidden)
    end

    MSG_EMPTY_REF_OR_PATH = 'File path or ref empty'
    MSG_MISSING_REDIRECT_URL = 'Missing redirect url'
    MSG_RAW_ONLY_REPO = 'Only allow Repo to download raw'
    MSG_NOT_FOUND = '404 not found!'
    MSG_WIKI_NOT_ENABLED = 'wiki not enabled!'
    MSG_REPO_NOT_FOUND = 'Repository not found'
    MSG_UNAUTHORIZED = 'Unauthorized'
    MSG_PUBLIC_KEY_NOT_FOUND = 'Public key not found'
    MSG_BAD_ACTION = 'Disallowed action'
    MSG_TRANSFER = 'The Repository is transfer, please wait a moment'
    MSG_ENT_NOT_SSH = "Pull/Push via SSH is forbidden due to team's security setting"
    MSG_ENT_NOT_HTTP = "Pull/Push via HTTPS is forbidden due to team's security setting"
    MSG_INVALID_USERNAME = 'The token username invalid'
    MSG_DEPLOY_KEY_PUSH = 'DeployKey does not support push code'
    MSG_DEPLOY_KEY_NOT_REPO = 'DeployKey only support access repo'
    MSG_DEPLOY_KEY_NOT_ENABLED = 'DeployKey not found from repo or not enabled'
    MSG_ACCESS_DENIED = 'Access denied'
    MSG_ENT_WIKI_NOT_PUSH = 'Team wiki not support push'
    MSG_ENT_WIKI_ONLY_ADMIN = 'Team wiki only support admin clone'
    MSG_INVALID_USER = 'Invalid user credentials'
    MSG_USER_BLOCKED = 'User is blocked'
    MSG_REJECT_PROTECTED_BRANCH = 'No permission to push this protected branch'
    MSG_REJECT_READONLY_BRANCH = 'Do not allow push to readonly branch'
    MSG_USER_INCORRECT = 'Incorrect username or password'
    MSG_UNVERIFIED_EMAIL = 'Unverified email'

    MSG_RIME_NOT_ACTIVE = 'Rime is not active'
    MSG_RIME_FLIPPED_REJECT_PUSH = 'Rime is flipped, reject push'

    OAUTH_TOKEN_NOT_AVAILABLE = 'The Token is not available'
    OAUTH_TOKEN_MISSING_REPOS = 'The scopes you authorize do not include "repos" scope'
    OAUTH_TOKEN_MISSING_PULL_CODE = 'The scopes you authorize do not include "pull_code" scope'
    OAUTH_TOKEN_EXPIRE = 'Oauth: Access token is expired'
    OAUTH_TOKEN_INCORRECT = 'Incorrect username or password (access token)'

    def initialize(pwn, params = {})
      @pwn = pwn.sub(/\.git$/, '')
      @params = params
      @key_id = @params[:key_id]
    end

    protected
    def subject
      @subject ||= if team_wiki?
                     WikiSpace.find_by_path_with_namespace(@pwn)
                   elsif wiki?
                     Repo.find_with_namespace(@pwn.gsub(/\.wiki$/, ''))
                   else
                     Repo.find_with_namespace(@pwn)
                   end
    end

    def wiki?
      @pwn.end_with?('.wiki')
    end

    def team_wiki?
      @pwn.end_with?('.team.wiki')
    end

    def ssh?
      @key_id.present? && @key_id.to_i > 0
    end

    def http?
      !ssh?
    end

    def anonymous?
      !ssh? && @username.blank? && @passwd.blank?
    end

    # git-over-HTTP Basic Auth accepts either one of the user's personal access
    # tokens (repo/wiki scope: read to pull, write to push) or their real
    # account password in the password field.
    def passwd_auth?(user, password)
      return false if password.blank?

      PersonalAccessToken.git_auth?(user, password, write: push?, wiki: wiki?) || user.valid_password?(password)
    end

    # Overridden by services that can tell pull from push
    def push? = false

    def from_browser?
      @from_browser ||= Gitskiff::UserAgent.from_browser?(@params[:client_user_agent])
    end

    def raise_error!(message, result = STATUS_ACCESS_DENIED)
      raise ValidationError, [ message, result ].to_s
    end

    def error(error_message)
      err_msg = JSON.parse error_message
      return { result: STATUS_INTERNAL_ERROR, message: 'The format of the error message is incorrect' } unless err_msg.length == 2
      {
        result: err_msg[1],
        message: err_msg[0]
      }
    end
  end
end
