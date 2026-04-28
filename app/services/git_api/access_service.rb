module GitApi
  class AccessService < ::GitApi::BaseService
    RIME_NAME_PREFIX = 'gitskiff.rime:'
    RIME_LATEST_PREFIX = 'gitskiff.rime.latest:'

    def initialize(*args)
      super
      @username = @params[:username]&.gsub(/^[[:space:]]+|[[:space:]]+$/, '')
      @username = @username&.gsub(/^[\u001b]+|[\u001b]+$/, '')
      @passwd = @params[:passwd]
      @src = @params[:src]
      @action = @params[:action]&.to_sym
      @user = @params[:user]
      @is_info = !!@params[:is_info]
      @request = @params[:request]
    end

    def execute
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
        if email&.confirmed? || email&.used?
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

      return unless wiki?
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.wiki_info.nil?
      raise_error!(MSG_WIKI_NOT_ENABLED, STATUS_NOT_FOUND) unless subject.wiki_enabled
    end

    # after auth
    def validate_subject_extend!
      raise_error!("The Repository has been blocked. see: https://#{Settings.gitskiff.host}/#{@pwn}") if subject.try(:block?)
      return unless subject.is_a?(Repo) && push?
      raise_error!("The Repository is garbage collecting, please wait a moment. see: https://#{Settings.gitskiff.host}/#{@pwn}/settings#git-gc") if subject&.try(:git_gc_locked?)
    end

    # Override By Premium
    def ignore_ip_checking(team, user = nil)
      true if user&.is_admin? || team.is_admin?(user)
    end

    def validate_team!(user = nil)
      return unless subject.in_team?
      team = subject.team

      if ssh? && !team.ssh_push_pull?
        raise_error!(MSG_ENT_NOT_SSH)
      end

      if http? && !team.https_push_pull?
        raise_error!(MSG_ENT_NOT_HTTP)
      end

      if subject.is_a?(Repo)
        raise_error!("'#{client_ip}' is forbidden due to repo's  setting ip whitelist(or blacklist)") unless team.owner_id == user&.id || subject.legal_ip?(client_ip)
      end

      return if ignore_ip_checking(team, user)

      unless team.legal_ip?(client_ip)
        raise_error!("'#{client_ip}' is forbidden due to team's security setting ip whitelist(or blacklist)")
      end
    end

    def client_ip
      @src || '127.0.0.1'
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

    def anonymous_handler
      if push? || team_wiki? || !subject&.visibility_public?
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

      raise_error!(MSG_DEPLOY_KEY_NOT_REPO) if code? || team_wiki?
      validate_team!
      validate_subject_extend!

      return success if subject.visibility_public?

      deploy_key_repo = DeployKeysRepo.find_by(repo_id: subject.id, deploy_key_id: key.id)

      raise_error!(MSG_DEPLOY_KEY_NOT_ENABLED)  unless
        deploy_key_repo.present? && deploy_key_repo.enabled

      send_access_log
      success
    end

    def http_lockup_user
      users = find_by_login
      return users if users.present?

      # for oauth_token
      oauth_access = OauthAccessToken.find_active_by_token(@passwd)
      raise_error!(OAUTH_TOKEN_INCORRECT, STATUS_UNAUTHORIZED) if oauth_access.blank?
      raise_error!(OAUTH_TOKEN_EXPIRE) if oauth_access.expired?

      raise_error!(OAUTH_TOKEN_MISSING_REPOS) unless oauth_access.include_repos?

      oauth_access.application.add_access_count
      oauth_access.user.set_login_ip(client_ip)
      user = oauth_access.user
      if user.username != @username && user.email != @username &&
        @username != 'oauth2' && @username != 'gitskiff.com'
        raise_error!(MSG_INVALID_USERNAME)
      end

[ user ]
    end

    def authorize_team_wiki(users = [])
      return unless team_wiki?
      raise_error!(MSG_ENT_WIKI_NOT_PUSH) if push?
      users.each do |user|
        return success(user) if user&.is_admin?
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
      return if user&.is_admin? && !UsersRepo.where(user_id: user.id, repo_id: subject.id)

      access_type = if ssh?
                      pull? ? AccessLog::SSH_PULL : AccessLog::SSH_PUSH
                    else
                      pull? ? AccessLog::HTTP_PULL : AccessLog::HTTP_PUSH
                    end
      AccessLog.create_access_async(subject, user, access_type, client_ip)
    end

    def full_path
      disk_path =  if wiki?
                     wiki_path = subject.wiki_info&.disk_path
                     wiki_path.present? ? wiki_path : "#{subject.disk_path}.wiki"
                   else
                     subject.disk_path
                   end
      File.join(Gitskiff.config.gitskiff.repos_path, "#{disk_path}.git")
    end

    def repo_rime_id
      !team_wiki? && wiki? ? "W#{subject.wiki_info&.id}" : "R#{subject.id}"
    end

    def rime_id
      case subject.class.to_s
      when 'Repo'
        repo_rime_id
      when 'Code'
        "C#{subject.id}"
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
      return subject.storages unless wiki?
      wiki_storage = subject.wiki_info&.storages
      wiki_storage.present? ? wiki_storage : subject.storages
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
        dnffs: false
      }

      readonly_enable = false
      broken_expose_email_enabled_and_exit = false

      res[:rrcl] = subject.try(:concurrence_quota) if subject.try(:concurrence_quota)

      if user.present?
        res[:uid] = user.id
        res[:su] = true if user.is_admin?
        broken_expose_email_enabled_and_exit = user.try(:broken_expose_email_enabled?) && user.emails.present?
      end

      if subject.is_a?(Repo)
        res[:rid] = subject.id
        res[:dnffs] = subject.forbid_force_push
        readonly_enable = subject.try(:can_readonly?)
      end

      if push?
        res[:roa] = readonly_enable
        res[:push_checks] = readonly_enable || broken_expose_email_enabled_and_exit || has_push_config?(subject, user)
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
