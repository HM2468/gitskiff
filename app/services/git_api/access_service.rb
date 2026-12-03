module GitApi
  class AccessService < ::GitApi::BaseService
    RIME_NAME_PREFIX = 'gitskiff.rime:'
    RIME_LATEST_PREFIX = 'gitskiff.rime.latest:'

    def initialize(*args)
      super
      @username = @params[:username]&.gsub(/^[[:space:]]+|[[:space:]]+$/, '')
      @username = @username&.gsub(/^[\u001b]+|[\u001b]+$/, '')
      @passwd = @params[:passwd]
      @action = @params[:action]&.to_sym
      @user = @params[:user]
      @is_info = !!@params[:is_info]
      @request = @params[:request]
    end

    def call
      validate_action!
      if user_present?
        authorize_effective_user([ @user ])
      elsif ssh?
        ssh_handler
      elsif anonymous?
        anonymous_handler
      else
        http_handler
      end
    rescue ValidationError => ex
      error(ex.message)
    end

    protected
    def user_present?
      @user.present? && @user.is_a?(User)
    end

    def push?
      @action == :push_code || @action == :upload
    end

    def pull?
      !push?
    end

    # find user and passwd_auth success
    def find_by_login
      user = User.find_by_username(@username)
      user.present? && passwd_auth?(user, @passwd) ? [ user ] : []
    end

    def find_by_virtual_email
      identity = @username.split(Email::VIRTUAL).first
      if identity == User::INCLUDE_PLUS_USERNAME
        user = User.find_by(username: identity)
        return user.present? && passwd_auth?(user, @passwd) ? [ user ] : []
      end
      user = identity.include?('+') ? User.find_by(id: identity.split('+').first) : User.find_by(username: identity)
      user.present? && passwd_auth?(user, @passwd) ? [ user ] : []
    end

    def find_by_email
      user_unconfirmed = []
      users = []
      return find_by_virtual_email if @username.end_with?(Email::VIRTUAL)
      emails = Email.unscoped.where(email: @username)
      emails.each do |email|
        if email&.active? || email&.imported?
          user = email.try(:user)
          next if user.blank?
          users << user if passwd_auth?(user, @passwd)
        else
          user_unconfirmed << email.try(:user)
        end
      end

      user_unconfirmed.each do |user|
        next if user.blank?
        users << user if passwd_auth?(user, @passwd)
      end
      users
    end

    def validate_action!
      return if [ :download_code, :push_code ].include?(@action)
      raise_error!(MSG_BAD_ACTION)
    end

    def validate_subject!
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.nil?

      return if team_wiki? || !wiki?
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.wiki_space.nil?
    end

    # after auth
    def validate_subject_extend!
      return unless subject.is_a?(Repo) && push?
      raise_error!("The Repository is garbage collecting, please wait a moment. see: #{Settings.gitskiff.url}/#{@pwn}/settings#git-gc") if subject&.try(:git_gc_locked?)
    end

    def validate_team!(user = nil)
      return unless subject.team_scoped?
      team = subject.team

      if ssh? && !team.ssh_push_pull?
        raise_error!(MSG_ENT_NOT_SSH)
      end

      if http? && !team.https_push_pull?
        raise_error!(MSG_ENT_NOT_HTTP)
      end
    end

    def ssh_handler
      key = Key.find_by(id: @key_id)
      raise_error!(MSG_PUBLIC_KEY_NOT_FOUND, STATUS_UNAUTHORIZED) if key.blank?
      verify_result = key.is_a?(DeployKey) ? deploy_key_handler(key) : authorize_effective_user([ key.user ])
      key.update_visit_async if verify_result.present? && verify_result[:result] == STATUS_SUCCESS
      verify_result
    end

    def http_handler
      users = http_lockup_user
      raise_error!(OAUTH_TOKEN_INCORRECT, STATUS_UNAUTHORIZED) if users.blank?
      authorize_effective_user(users)
    end

    # Only a repository public to visitors (Repo#public_to?: the
    # anonymous_git_access system setting) is pulled without credentials
    def anonymous_handler
      if push? || team_wiki? || !subject&.public_to?(nil)
        raise_error!(MSG_UNAUTHORIZED, STATUS_UNAUTHORIZED)
      end

      validate_subject!
      validate_team!
      validate_subject_extend!
      send_access_log
      success
    end

    def deploy_key_handler(key)
      validate_subject!
      raise_error!(MSG_DEPLOY_KEY_PUSH, STATUS_UNAUTHORIZED) if push?

      # system inside key
      return success if key.system?

      raise_error!(MSG_DEPLOY_KEY_NOT_REPO) if wiki?
      validate_team!
      validate_subject_extend!

      # A deploy key is no user: it pulls a public repository as a visitor
      return success if subject.public_to?(nil)

      deploy_key_repo = RepoKeyRef.find_by(repo_id: subject.id, deploy_key_id: key.id)

      raise_error!(MSG_DEPLOY_KEY_NOT_ENABLED)  unless
        deploy_key_repo.present? && deploy_key_repo.enabled

      send_access_log
      success
    end

    def http_lockup_user
      users = find_by_login
      return users if users.present?

      # OAuth access token as the password: needs repo (wiki for *.wiki
      # repositories) scope, read to pull and write to push; MCP tokens don't count
      oauth_access = OauthAccessToken.authenticate(@passwd)
      raise_error!(OAUTH_TOKEN_INCORRECT, STATUS_UNAUTHORIZED) unless oauth_access&.for_api?
      raise_error!(OAUTH_TOKEN_MISSING_SCOPE) unless oauth_access.allows?(wiki? ? 'wiki' : 'repo', push? ? 'write' : 'read')

      user = oauth_access.user
      if user.username != @username && user.email != @username && @username != 'oauth2'
        raise_error!(MSG_INVALID_USERNAME)
      end

      oauth_access.touch_last_used!
      [ user ]
    end

    def authorize_team_wiki(users = [])
      return unless team_wiki?
      raise_error!(MSG_ENT_WIKI_NOT_PUSH) if push?
      users.each do |user|
        return success(user) if user&.super_admin?
      end
      raise_error!(MSG_ENT_WIKI_ONLY_ADMIN)
    end

    def authorize_effective_user(users)
      validate_subject!
      return authorize_team_wiki(users) if team_wiki?
      user = nil
      err_msg = nil
      users.each do |u|
        begin
          if can!(u, @action, subject)
            user = u
            break
          end
        rescue => ex
          err_msg = ex.message
        end
      end
      raise_error!(err_msg || MSG_ACCESS_DENIED) if user.blank?
      @request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= user&.username if @request.present?
      validate_team!(user)
      validate_subject_extend!
      send_access_log(user)
      success(user)
    end

    def send_access_log(user = nil)
      return unless subject.is_a?(Repo)
      return if user&.super_admin?

      access_type = if ssh?
                      pull? ? 'ssh_pull' : 'ssh_push'
                    else
                      pull? ? 'http_pull' : 'http_push'
                    end
      AccessLog.create_access_async(subject, user, access_type)
    end

    def full_path
      File.join(Gitskiff.config.gitskiff.repos_path, "#{wiki_subject&.disk_path || subject.disk_path}.git")
    end

    def repo_rime_id
      !team_wiki? && wiki? ? "W#{subject.wiki_space&.id}" : "R#{subject.id}"
    end

    def rime_id
      case subject.class.to_s
      when 'Repo'
        repo_rime_id
      else
        "W#{subject.try(:id)}"
      end
    end

    def error(error_message)
      err_msg = JSON.parse error_message
      return unless err_msg.length == 2
      {
        result: err_msg[1],
        message: err_msg[0]
      }
    end

    def rime_info
      rime_info_key = "#{RIME_NAME_PREFIX}#{subject_storage}"
      @rime_info ||= Gitskiff::Application.config.redis_cratos.get(rime_info_key)
    end

    def rime_latest
      rime_latest_key = "#{RIME_LATEST_PREFIX}#{subject_storage}"
      @rime_latest ||= Gitskiff::Application.config.redis_cratos.hget(rime_latest_key, rime_id)
    end

    def rime_syncing?
      rime_latest.present?
    end

    def rime_flipped?(rime_master)
      rime_latest.present? && rime_latest.split(';').first != rime_master
    end

    def subject_storage
      wiki_subject&.storages.presence || subject.storages
    end

    # The WikiSpace backing a `.wiki` request. For `.team.wiki` the subject
    # already _is_ the WikiSpace; for a repo wiki it hangs off the Repo.
    def wiki_subject
      return nil unless wiki?

      team_wiki? ? subject : subject.wiki_space
    end

    def rime_address
      return subject_storage unless Settings.gitskiff.rime.enabled
      push? ? rime_write_node : rime_read_node
    end

    def rime_write_node
      return subject_storage if rime_info.blank?
      raise_error!(MSG_RIME_NOT_ACTIVE) unless rime_info.start_with?('+') || rime_info.start_with?('*')
      rime_master =  rime_info[1..-1].split(';').first
      raise_error!(MSG_RIME_FLIPPED_REJECT_PUSH) if rime_flipped?(rime_master)
      rime_master
    end

    def rime_node_active?(info)
      return false if info.start_with?('-')
      return false if info.start_with?('$')
      true
    end

    def rime_read_node
      return subject_storage if rime_info.blank?
      raise_error!(MSG_RIME_NOT_ACTIVE) unless rime_info.start_with?('+') || rime_info.start_with?('*')
      rime_master =  rime_info[1..-1].split(';').first
      if rime_syncing?
        return rime_flipped?(rime_master) ? rime_latest.split(';').first : rime_master
      end

      rime_item = rime_info[1..-1].split(';').select do |info|
        rime_node_active?(info)
      end
      return subject_storage if rime_item.blank?

      rime_item.sample
    end

    def success(user = nil)
      res = {
        result: STATUS_SUCCESS,
        address: rime_address,
        path: full_path,
        rimeid: rime_id,
        gl_repository: subject.gl_repository,
        dnffs: false
      }

      readonly_enable = false
      res[:rrcl] = subject.try(:concurrence_quota) if subject.try(:concurrence_quota)

      if user.present?
        res[:uid] = user.id
        res[:su] = true if user.super_admin?
      end

      if subject.is_a?(Repo)
        res[:rid] = subject.id
        res[:dnffs] = subject.forbid_force_push
        readonly_enable = subject.try(:readonly_enabled?)
      end

      if push?
        res[:roa] = readonly_enable
        res[:push_checks] = readonly_enable || has_push_config?(subject, user)
      end

      res
    end

    private

    def has_push_config?(subject, user)
      return false unless subject.is_a?(Repo)

      config = subject.fetch_push_config_without_create
      return false if config.nil?
      config.push_checks_enabled?(subject, user)
    end
  end
end
