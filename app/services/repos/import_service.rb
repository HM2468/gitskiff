module Repos
  class ImportService < ApplicationService
    attr_accessor :repo, :current_user, :params

    def initialize(user, params, team = nil)
      @current_user, @params = user, params.dup
      @team = team
    end

    def cache_key
      "import-repo-check:#{params[:import_url]}:#{params[:user_sync_code]}:#{params[:password_sync_code]}"
    end

    def try_repo_import_with_cache
      result = try_repo_import
      Rails.cache.write(cache_key, try_repo_import, expires_in: 1.minute)
      result
    end

    def try_repo_import
      begin
        supported_schemes = %w[http https git]
        uri = URI(params[:import_url])
        if supported_schemes.exclude?(uri.scheme)
          message = 'Please use the http(s)/git protocol'
          return ServiceResponse.error(message:, http_status: 403)
        end
        if uri.scheme == 'git'
          unless uri.path.length > 1
            message = 'Error address'
            return ServiceResponse.error(message:, http_status: 403)
          end
        else
          url = uri.to_s.sub(/(\/*|\.git)$/, '').concat('.git/info/refs?service=git-upload-pack')
          Gitskiff::UrlBlocker.validate!(
            url,
            schemes: supported_schemes,
            allow_localhost: false,
            allow_local_network: false,
            allow_internal: false
          )
          response = RestClient::Request.execute(
            method: :get,
            timeout: 10,
            max_redirects: 0,
            verify_ssl: true,
            url:,
            user: params[:user_sync_code],
            password: params[:password_sync_code]
          )
          unless response.code.to_s.start_with?('2')
            message = 'This repository can not import'
            return ServiceResponse.error(message:, http_status: 403)
          end
        end

        uri.host =~ /((gitskiff|github|gitskiff|bitbucket)\.com)$/
        if $1 == 'gitskiff.com'
          message = ''
        else
          message = ('You are trying to import a repository from %{site}, and there may be slow import tickets due to network reasons.' % { site: $1 || 'Third-party Git' })
        end
        ServiceResponse.success(message:, payload: { result: 'success', message: })
      rescue RestClient::Unauthorized, RestClient::Forbidden
        message = params[:user_sync_code].present? && params[:password_sync_code].present? ?
                    'Account or password incorrect' : 'The repository you need to import may be a private repository that you do not have access to. You can provide an account and password (or personal token) that has access to this repository. This information is only used for this code synchronization and will not be recorded.'
        ServiceResponse.success(message:, payload: { result: 'private', message: })
      rescue RestClient::Exceptions::OpenTimeout
        message = 'Verification of import address timed out, please try again later'
        ServiceResponse.error(message:, http_status: 400)
      rescue RestClient::NotFound
        message = 'Repository not found'
        ServiceResponse.error(message:, http_status: 400)
      rescue OpenSSL::SSL::SSLError, RestClient::SSLCertificateNotVerified
        message = 'The currently imported Git repository uses an untrusted SSL certificate, which causes the system unable to import it correctly. Please replace it with a trusted SSL certificate or import it manually.'
        ServiceResponse.error(message:, http_status: 400)
      rescue Gitskiff::UrlBlocker::BlockedUrlError => e
        ServiceResponse.error(message: e.message, http_status: 400)
      rescue => ex
        Gitskiff::AppLogger.error("#{self.class.name}##{__method__}; import_url: #{params[:import_url]}; #{ex.class}: #{ex.message}")
        message = 'Cannot import'
        ServiceResponse.error(message:, http_status: 400)
      end
    end
  end
end
