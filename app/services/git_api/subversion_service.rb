module GitApi
  class SubversionService < ::GitApi::AccessService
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
      validate_permission!
      validate_team!
      validate_branch!
    end

    def validate_user!
      @user = if @username.present?
                user = User.find_by_login(@username)
                raise_error!(MSG_USER_INCORRECT) unless user.present? && passwd_auth?(user, @passwd)
                user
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

    def validate_team!
      return unless subject.in_team?
      nil if @user&.is_admin?
    end

    def validate_branch!
      return if @branch.present? && @branch != 'HEAD'
      @branch = subject.default_branch rescue 'master'
    end

    def validate_permission!
      raise_error!(MSG_ACCESS_DENIED) unless can!(@user, :download_code, subject)
    rescue => ex
      raise_error!(ex.message)
    end

    def writeable?
      protected_branch = subject.fetch_protected_branch_by_name(@branch)
      return can?(@user, :push_code, subject) if protected_branch.blank? || protected_branch.try(:normal?)
      return protected_branch.really_protected_allow_push?(@user) if protected_branch.try(:protected?)
      return false if protected_branch.try(:is_readonly?)
      false
    end

    def email
      if @user.try(:keep_email_private_enabled?)
        return @user.pseudo_email
      end

      @user.broken_commit_email
    end

    def success
      writable = writeable?
      res = {
        result: STATUS_SUCCESS,
        name: @user.name,
        address: subject.storages,
        path: full_path,
        rimeid: rime_id,
        uid: @user.id,
        email:,
        rid: subject.id,
        writable:,
        writeable: writable,
        rlimit: subject.space_limit_m,
        flimit: subject.single_file_limit
      }

      if subject.try(:can_readonly?)
        res.merge!(dirs: subject.readonly_items_under_branch(@branch).pluck(:path))
      end
      res
    end
  end
end
