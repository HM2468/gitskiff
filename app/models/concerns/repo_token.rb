module RepoToken
  extend ActiveSupport::Concern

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
end
