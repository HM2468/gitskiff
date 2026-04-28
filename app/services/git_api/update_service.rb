module GitApi
  class UpdateService < ::GitApi::BaseService
    def initialize(*args)
      super
      @user_id = @params[:user_id]
      @branch = @params[:branch]
      @request = @params[:request]
    end

    def execute
      validate!
      success
    rescue ValidationError => ex
      error(ex.message)
    end

    private
    def validate!
      validate_user!
      validate_subject!
    end

    def validate_user!
      @user = if ssh?
                key = Key.find_by(id: @key_id)
                raise_error!(MSG_DEPLOY_KEY_PUSH) if key.is_a?(DeployKey)
                key.user
              else
                User.find_by(id: @user_id)
              end
      raise_error!(MSG_INVALID_USER) if @user.blank?
      # set unicorn access log gitskiff_user
      @request.env[Gitskiff::Middleware::CommonLogger::GITSKIFF_USER] ||= @user&.username if @request.present?
      raise_error!(MSG_USER_BLOCKED) if @user.blocked?
    end

    def validate_subject!
      raise_error!(MSG_REPO_NOT_FOUND) if subject.nil?
      raise_error!(MSG_REPO_BLOCKED) if subject.try(:block?)
    end

    def success
      res = { result: STATUS_SUCCESS }
      if  subject.is_a?(Repo)
        res.merge!(fetch_repo_push_rule(subject, @user))
        if subject.try(:can_readonly?) && @branch.present?
          res.merge!(dirs: subject.readonly_items_under_branch(@branch).pluck(:path))
        end
      end

      if @user.try(:broken_expose_email_enabled?)
        res.merge!(emails: @user.emails.pluck(:email).join(';'))
      end

      res
    end

    def fetch_repo_push_rule(repo, user)
      push_config = repo.fetch_push_config_without_create
      return {} if push_config.nil?
      commit_message_regex = push_config.restrict_commit_message ? push_config.commit_message_regex : ''
      commit_emails = push_config.restrict_push_own_commit ? user.commit_emails : []
      {
        cmrule: commit_message_regex,
        esuffixs: push_config.author_email_suffixes,
        efilter: commit_emails,
        accheck: push_config.restrict_push_own_commit || false
      }
    end
  end
end
