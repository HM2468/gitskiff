module RepoToken
  extend ActiveSupport::Concern

  def generate_sharedtoken(user_id, key_id, expires_at, action = 'download')
    user_id = 0 if user_id.blank?
    key_id = 0 if key_id.blank?
    str = "#{action}$#{self.id}$#{expires_at}$#{user_id}$#{key_id}"
    sigss = OpenSSL::HMAC.digest('SHA256', Repo::TOKEN_SECRET, str)
    b64_str = CGI.escape(Base64.strict_encode64(sigss))
    "#{expires_at}$#{user_id}$#{key_id}$#{b64_str}"
  end

  def validate_sharedtoken(token, action = 'download')
    token_arr = token.split('$')
    return nil if token_arr.length != 4
    expires_at = token_arr[0].to_i
    user_id = token_arr[1].to_i
    key_id = token_arr[2].to_i

    return nil if expires_at < Time.now.to_i
    return nil if token != generate_sharedtoken(user_id, key_id, expires_at, action)
    { user_id:, key_id:, expires_at: }
  end

  def generate_token(username, action = :download_code)
    expires_at = (Time.now + 3.day)
    str = "#{self.id}|#{expires_at.to_i}|#{username}|#{action}|#{SecureRandom.hex(2)}"
    token = Crypt.des_encrypt(Repo::TOKEN_SECRET, str)
    { token:, username:, expires_at: expires_at.iso8601 }
  end

  def validate_token(token)
    begin
      str = Crypt.des_decrypt(Repo::TOKEN_SECRET, token)
      arr = str.split('|')
      p_id = arr[0]
      expires_at = Time.at(arr[1].to_i)
      username = arr[2]
      action = arr[3]

      if expires_at > Time.now && p_id.to_i == self.id
        { token:, username:, expires_at: expires_at.iso8601, action: }
      else
        nil
      end
    rescue => ex
      nil
    end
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
    LfsFetchWorker.perform_async(id, user_id, authenticated_url)
  end
end
