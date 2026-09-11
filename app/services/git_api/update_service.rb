module GitApi
  class UpdateService < ::GitApi::BaseService
    def initialize(*args)
      super
      @user_id = @params[:user_id]
      @branch = @params[:branch]
      @request = @params[:request]
    end

    def call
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
    end

    def success
      res = { result: STATUS_SUCCESS }
      if  subject.is_a?(Repo)
        res.merge!(fetch_repo_push_rule(subject, @user))
        if subject.try(:readonly_enabled?) && @branch.present?
          res.merge!(dirs: subject.readonly_items_under_branch(@branch).pluck(:path))
        end
      end

      res
    end

    def fetch_repo_push_rule(repo, user)
      push_config = repo.fetch_push_config_without_create
      return {} if push_config.nil?
      # Admin bypass (except_manager) + global switch: skip all rules
      return {} unless push_config.allow_invoke?(repo, user)

      {
        cmrule: push_config.restrict_commit_message ? push_config.commit_message_regex : '',
        esuffixs: push_config.restrict_author_email_suffix ? push_config.author_email_suffixes : [],
        regcheck: push_config.require_author_email_registered || false,
        efilter: rule_emails(push_config, user),
        accheck: push_config.restrict_push_own_commit || false,
        maxcommits: Gitskiff.config.gitskiff.push_rules_max_commits.to_i
      }
    end

    # Registered emails of the pusher, used by both "author email must be
    # registered" (narrowed to the pusher's own emails) and commit ownership.
    def rule_emails(push_config, user)
      return [] unless push_config.require_author_email_registered || push_config.restrict_push_own_commit
      user.commit_emails
    end
  end
end
