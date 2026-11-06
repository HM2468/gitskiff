module Repos
  class ImportService < Service::RepoBase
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
          response = Gitskiff::HttpRequest.request(
            :get, url, timeout: 10, user: params[:user_sync_code].presence, password: params[:password_sync_code]
          )
          case response.code
          when 401, 403
            return private_repo_response
          when 404
            return ServiceResponse.error(message: 'Repository not found', http_status: 400)
          end
          unless response.success?
            message = 'This repository can not import'
            return ServiceResponse.error(message:, http_status: 403)
          end
        end

        # Repositories on this instance import locally; any other host may be slow
        if uri.host == ::Settings.gitskiff.host
          message = ''
        else
          site = uri.host.to_s[/(?:github|gitlab|bitbucket)\.com\z/] || 'Third-party Git'
          message = ('You are trying to import a repository from %{site}, and there may be slow import tickets due to network reasons.' % { site: })
        end
        ServiceResponse.success(message:, payload: { result: 'success', message: })
      rescue Gitskiff::HttpRequest::TimeoutError
        message = 'Verification of import address timed out, please try again later'
        ServiceResponse.error(message:, http_status: 400)
      rescue OpenSSL::SSL::SSLError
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

    private

    def private_repo_response
      message = params[:user_sync_code].present? && params[:password_sync_code].present? ?
                  'Account or password incorrect' : 'The repository you need to import may be a private repository that you do not have access to. You can provide an account and password (or personal token) that has access to this repository. This information is only used for this code synchronization and will not be recorded.'
      ServiceResponse.success(message:, payload: { result: 'private', message: })
    end
  end
end
