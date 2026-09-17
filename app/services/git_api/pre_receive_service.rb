module GitApi
  class PreReceiveService < ::GitApi::BaseService
    def initialize(*args)
      super
      @user_id = @params[:user_id]
      @branches = @params[:branches]
      @tags = @params[:tags]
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
    end

    def validate_branches!
      return unless subject.is_a?(Repo)
      return if wiki?
      @branches.each { |branch_name| validate_branch!(branch_name) }
    end

    def validate_branch!(branch_name)
      branch = subject.fetch_protected_branch_by_name(branch_name)
      policy = BranchProtectionPolicy.resolve_for(subject, branch_name)
      protection_state = if branch&.protection_source_manual?
                           branch.protection_state
                         else
                           BranchProtectionPolicy.protection_state_for(subject, branch_name)
                         end

      if protection_state == 'readonly'
        raise_error!(MSG_REJECT_READONLY_BRANCH)
      elsif protection_state == 'protected'
        raise_error!(MSG_REJECT_PROTECTED_BRANCH) unless policy&.user_can_push?(@user) || policy&.mode_review?
      end
    end

    def query_quota
      # A team-KB wiki space is not a Repo itself; quota comes from its
      # underlying KnowledgeBase repo. Without this the hook receives a zero
      # file limit and rejects every wiki commit.
      quota_subject = subject.is_a?(WikiSpace) ? subject.repo : subject
      return {} unless quota_subject.is_a?(Repo)

      quota_level = quota_subject.namespace.try(:level) || 1
      {
        repo_limitsize: quota_subject.space_quota,
        rlimit: quota_subject.space_quota,
        file_limitsize: quota_subject.single_file_limit,
        flimit: quota_subject.single_file_limit,
        isent: quota_subject.team_scoped?,
        level: quota_level,
        uflimit: fetch_max_file_size(quota_subject)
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
