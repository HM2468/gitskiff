module GitApi
  class RawService < ::GitApi::AccessService
    include ExtractsPath

    def initialize(*args)
      super
      @referer = @params[:referer] || nil
      @ref_with_path = URI.decode(@params[:ref_with_path])

      @repo = subject
      @ref, @file_path = extract_ref(@ref_with_path)
      @ref = @ref.strip

      @href = nil
    end

    def execute
      validate!

      handle!
    rescue ValidationError => ex
      error(ex.message)
    end

    private

    def validate!
      validate_repo!
      validate_ref_with_path!
      validate_action!
      validate_permission!
      validate_team!
    end

    def validate_repo!
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.nil?
      raise_error!(MSG_RAW_ONLY_REPO) unless subject.is_a?(Repo)
      return if @user&.shumei_content_admin?
      raise_error!("The Repository has been blocked. see: https://#{Settings.gitskiff.host}/#{@pwn}", STATUS_REPO_BLOCKED) if subject.block?
    end

    def validate_ref_with_path!
      raise_error!(MSG_EMPTY_REF_OR_PATH, STATUS_BAD_REQUEST) if @ref.blank? || @file_path.blank?
    end

    def validate_action!
      return if [ :download_repo_raw, :download_archive ].include?(@action)
      raise_error!(MSG_BAD_ACTION)
    end

    def validate_permission!
      return if can!(@user, :download_code, subject)
      raise_error!(MSG_ACCESS_DENIED)
    rescue => ex
      raise_error!(ex.message)
    end

    def validate_team!
      return unless subject.in_team?
      # 65535 admin skip
      return if @user&.is_admin?

      team = subject.team

      if subject.is_a?(Repo)
        raise_error!("'#{client_ip}' is forbidden due to repo's  setting ip whitelist(or blacklist)") unless team.owner_id == @user&.id || subject.legal_ip?(client_ip)
      end

      # user nil safe
      return if team.is_admin?(@user)
      return if team.legal_ip?(client_ip)

      raise_error!("'#{client_ip}' is forbidden due to team's security setting ip whitelist(or blacklist)")
    end

    def handle!
      if hot_linking?
        return redirect!
      end
      success!
    end

    def outer_chain?
      return false if @referer.blank?
      host = URI(@referer).host rescue nil
      host != Settings.gitskiff.host
    end

    def hot_linking?
      return false unless outer_chain?
      return false if @user.present?
      return false unless /\.(exe|zip|rar|mp3)$/.match(@file_path)
      back_url = CGI.escape("/#{@pwn}/raw/#{@ref_with_path}")
      @href = "/login?redirect_to_url=#{back_url}"
      true
    end

    def redirect!
      raise_error!(MSG_MISSING_REDIRECT_URL, STATUS_INTERNAL_ERROR) if @href.blank?

      {
        result: STATUS_REDIRECT,
        uid: @user&.id,
        href: @href
      }
    end

    def error(error_message)
      err_msg = JSON.parse error_message
      return { result: STATUS_INTERNAL_ERROR, message: 'The format of the error message is incorrect' } unless err_msg.length == 2
      {
        result: err_msg[1],
        message: err_msg[0],
        is_visible: subject&.visible?
      }
    end

    def success!
      {
        result: STATUS_SUCCESS,
        ref: @ref,
        file_path: @file_path,
        uid: @user&.id,
        rid: subject.id,
        address: rime_address,
        path: full_path,
        is_public: subject.visibility_public?,
        is_visible: subject.visible?
      }
    end
  end
end
