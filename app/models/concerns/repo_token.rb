module RepoToken
  extend ActiveSupport::Concern

  def generate_sharedtoken(user_id, key_id, expires_at, action = 'download')
    user_id = 0 if user_id.blank?
    key_id = 0 if key_id.blank?
    str = "#{action}$#{self.id}$#{expires_at}$#{user_id}$#{key_id}"
    sigss = OpenSSL::HMAC.digest('SHA256', repo_token_secret, str)
    b64_str = CGI.escape(Base64.strict_encode64(sigss))
    "#{expires_at}$#{user_id}$#{key_id}$#{b64_str}"
  end

  def validate_sharedtoken(token, action = 'download')
    token = token.to_s
    token_arr = token.split('$')
    return nil if token_arr.length != 4
    expires_at = token_arr[0].to_i
    user_id = token_arr[1].to_i
    key_id = token_arr[2].to_i

    return nil if expires_at < Time.now.to_i
    expected_token = generate_sharedtoken(user_id, key_id, expires_at, action)
    return nil unless ActiveSupport::SecurityUtils.secure_compare(token, expected_token)
    { user_id:, key_id:, expires_at: }
  end

  def blaze_archive_enabled?
    Settings.blaze_archive.enabled
  end

  def blaze_archive_url(branch:, format: 'zip', archive_dir: '')
    path = "/#{path_with_namespace}/repository/blazearchive/#{branch}.#{format}"
    expires_in = (DateTime.now() + Settings.blaze_archive.expires.minutes).to_i
    key = Settings.blaze_archive.token
    data = "GET\n#{path}\n#{expires_in}"
    signature = OpenSSL::HMAC.digest('SHA256', key, data)
    signature = CGI.escape(Base64.strict_encode64(signature))
    encode_branch = CGI.escape(branch)
    path = "/#{path_with_namespace}/repository/blazearchive/#{encode_branch}.#{format}"
    archive_url = "#{path}?Expires=#{expires_in}&Signature=#{signature}"
    archive_url += "&Archive_dir=#{archive_dir}" if archive_dir.present?
    archive_url
  end

  def fetch_lfs(user_id, authenticated_url)
    Lfs::FetchJob.perform_later(id, user_id, authenticated_url)
  end

  private

  def repo_token_secret
    Settings.gitskiff['git_password'].presence&.to_s || raise('GITSKIFF_GIT_PASSWORD is required')
  end
end
