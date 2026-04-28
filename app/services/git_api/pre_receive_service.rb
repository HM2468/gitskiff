module GitApi
  class PreReceiveService < ::GitApi::BaseService
    def initialize(*args)
      super
      @user_id = @params[:user_id]
      @branches = @params[:branches]
      @tags = @params[:tags]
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
      validate_branches!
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

    def validate_branches!
      return unless subject.is_a?(Repo)
      return if wiki?
      @branches.each { |branch_name| validate_branch!(branch_name) || validate_push_rule!(branch_name) }
    end

    def validate_branch!(branch_name)
      protected_branch = subject.fetch_protected_branch_by_name(branch_name)
      return if protected_branch.nil?
      protection_rule = protected_branch.repo.protection_rules.find { |rule| rule =~ protected_branch.name }

      if protected_branch.try(:protected?)
        raise_error!(MSG_REJECT_PROTECTED_BRANCH) unless protected_branch.really_protected_allow_push?(@user, false) || protection_rule&.review_mode?
      elsif protected_branch.try(:is_readonly?)
        raise_error!(MSG_REJECT_READONLY_BRANCH)
      end
    end

    def validate_push_rule!(branch_name)
      return unless subject.is_a?(Repo)
      unless subject.match_branch_rule?(@user, branch_name)
        raise_error!('You are not allowed to push code to this branch of the repo due to branch rule limit(Branch name does not follow the rules)')
      end
    end

    def query_quota
      return {} if !subject.is_a?(Repo) && !subject.is_a?(Code)
      quota_level = subject.namespace.try(:level) || 1
      {
        repo_limitsize: subject.space_limit_m,
        rlimit: subject.space_limit_m,
        file_limitsize: subject.single_file_limit,
        flimit: subject.single_file_limit,
        isent: subject.in_team?,
        level: quota_level,
        uflimit: fetch_max_file_size(subject)
      }
    end

    def success
      res = {
        result: STATUS_SUCCESS
      }

      res.merge(query_quota)
    end

    def fetch_max_file_size(subject)
      return 0 unless subject.is_a? Repo
      push_config = subject.fetch_push_config_without_create
      return 0 if push_config.nil?
      return 0 unless push_config.allow_invoke?(subject, @user)

      push_config.restrict_file_size ? push_config.max_file_size : 0
    end
  end
end
