module GitApi
  class PreReceiveService < ::GitApi::BaseService
    def initialize(*args)
      super
      @user_id = @params[:user_id]
      @branches = @params[:branches]
      @tags = @params[:tags]
      @request = @params[:request]
      @protocol = @params[:protocol]
      # /allowed resolves the exact Git subject, including a repo wiki whose
      # path-based lookup would otherwise resolve to the code repository.
      @subject = @params[:subject] if @params.key?(:subject)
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
      if @params.key?(:revisions)
        PushValidationService.new(subject, @user, @params[:revisions]).validate!
      end
    end

    def validate_user!
      @user = if ssh?
                key = Key.find_by(id: @key_id)
                raise_error!(MSG_DEPLOY_KEY_PUSH) if key.is_a?(DeployKey)
                key&.user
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
        raise_error!(MSG_REJECT_PROTECTED_BRANCH) unless policy&.user_can_push?(@user) || web_merge_allowed?(policy)
      end
    end

    # Web writes (merges, web edits) are authorized by the service that issues
    # them — MergeService checks the merge permission, file and branch services
    # the push permission — so a web write also passes on the merge permission
    # alone, as in GitLab. Git pushes need the push permission.
    def web_merge_allowed?(policy)
      @protocol == 'web' && policy&.user_can_merge?(@user)
    end

    def success
      { result: STATUS_SUCCESS }
    end
  end
end
