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
    # 423
    STATUS_REPO_BLOCKED = 15
    # 451
    STATUS_REPO_INVISIBLE = 16
    # 301
    STATUS_REDIRECT = 31
    # raw File is locked
    STATUS_BLOCK_RAW = 41

    MSG_EMPTY_REF_OR_PATH = 'File path or ref empty'
    MSG_MISSING_REDIRECT_URL = 'Missing redirect url'
    MSG_RAW_ONLY_REPO = 'Only allow Repo to download raw'
    MSG_NOT_FOUND = '404 not found!'
    MSG_WIKI_NOT_ENABLED = 'wiki not enabled!'
    MSG_REPO_NOT_FOUND = 'Repository not found'
    MSG_REPO_BLOCKED = 'The Repository has been blocked'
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
      @subject ||= if code?
                     Code.find_with_username(@pwn)
                   elsif team_wiki?
                     WikiInfo.ent_wiki_find_with_namespace(@pwn)
                   elsif wiki?
                     Repo.find_with_namespace(@pwn.gsub(/\.wiki$/, ''))
                   else
                     Repo.find_with_namespace(@pwn)
                   end
    end

    def code?
      @pwn.end_with?('.code')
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
