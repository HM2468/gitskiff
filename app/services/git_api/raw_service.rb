module GitApi
  class RawService < ::GitApi::AccessService
    include ExtractsPath

    def initialize(*args)
      super
      @referer = @params[:referer] || nil
      @ref_with_path = CGI.unescape(@params[:ref_with_path])

      @repo = subject
      @ref, @file_path = extract_ref(@ref_with_path)
      @ref = @ref.strip

      @href = nil
    end

    def call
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
    end

    def validate_repo!
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.nil?
      raise_error!(MSG_RAW_ONLY_REPO) unless subject.is_a?(Repo)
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
        message: err_msg[0]
      }
    end

    def success!
      {
        result: STATUS_SUCCESS,
        ref: @ref,
        file_path: @file_path,
        uid: @user&.id,
        rid: subject.id,
        gl_repository: subject.gl_repository,
        address: rime_address,
        path: full_path,
        # Cache-Control: public and the raw-domain redirect are for content
        # visitors may read
        is_public: subject.public_to?(nil)
      }
    end
  end
end
