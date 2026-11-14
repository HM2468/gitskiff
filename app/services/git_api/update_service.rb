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
        if subject.try(:readonly_enabled?) && @branch.present?
          res.merge!(dirs: subject.readonly_items_under_branch(@branch).pluck(:path))
        end
      end

      res
    end
  end
end
