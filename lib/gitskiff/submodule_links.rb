# frozen_string_literal: true

module Gitskiff
  class SubmoduleLinks
    STANDARD_LINK_HOSTS = %w[gitskiff.com github.com git.gitskiff.net gitskiff.com].freeze

    Urls = Struct.new(:web, :tree)

    def initialize(repository)
      @repository = repository
      @cache_store = {}
    end

    def for(submodule, sha)
      submodule_url = submodule_url_for(sha, submodule.path)
      submodule_links_for_url(submodule.id, submodule_url)
    end

    private

    attr_reader :repository

    def submodule_urls_for(sha)
      @cache_store.fetch(sha) do
        submodule_urls = repository.submodule_urls_for(sha)
        @cache_store[sha] = submodule_urls
      end
    end

    def submodule_url_for(sha, path)
      urls = submodule_urls_for(sha)
      urls && urls[path]
    end

    def submodule_links_for_url(id, url)
      return unless url

      uri = submodule_url_to_uri(url)
      return unless uri && uri.path.present?

      uri.path = uri.path.chomp('.git')
      paths = uri.path.split('/').reject { |s| s.blank? }

      repo_path = paths.last
      namespace_path = (paths - [ repo_path ]).join('/')

      if standard_link_hosts.include?(uri.host)
        standard_links(uri.host, namespace_path, repo_path, id)
      elsif self_link_hosts.include?(uri.host)
        self_links(uri.host, namespace_path, repo_path, id)
      else
        Urls.new(uri.to_s)
      end
    end

    def submodule_url_to_uri(url)
      if %r{\A(git|ssh|http|https)://}.match(url)
        # git://
        # ssh://
        # http://
        # https://
        uri = URI.parse(url)
        uri.user = nil
        uri.password = nil
        unless %r{\Ahttp(s)?\Z}.match(uri.scheme)
          uri.scheme = 'http'
          uri.port = nil
        end
        uri
      elsif match = %r{\A\w*@([a-zA-Z0-9._-]*):([^\s]*)\Z}.match(url)
        # git@gitskiff.com:username/sample.git
        # xxx@xxxxx.xxx:xxx/xxx
        host = match[1]
        path = match[2].start_with?('/') ? match[2] : "/#{match[2]}"
        uri = URI::Generic.build(host:, path:)
        uri.scheme = 'http'
        uri
      elsif url.start_with?('../')
        path = File.join(repository.repo.path_with_namespace, url)
        path = Gitskiff::Git::PathHelper.normalize_path!(path)
        return nil if path.index('/').nil?

        uri = URI::Generic.build(host: self_link_hosts[0], path: "/#{path}")
        uri.scheme = 'http'
        uri
      else
        nil
      end
    rescue URI::InvalidURIError, URI::InvalidComponentError, Gitskiff::Git::PathHelper::InvalidPath
      nil
    end

    def self_link_hosts
      [ Settings.gitskiff.host ]
    end

    def standard_link_hosts
      STANDARD_LINK_HOSTS
    end

    def self_links(host, namespace, repo, commit)
      scheme = Settings.gitskiff.https ? 'https' : 'http'
      web_url  = "#{scheme}://#{host}/#{namespace}/#{repo}"
      tree_url = "#{web_url}/tree/#{commit}"
      Urls.new(web_url, tree_url)
    end

    def standard_links(host, namespace, repo, commit)
      web_url  = "https://#{host}/#{namespace}/#{repo}"
      tree_url = "#{web_url}/tree/#{commit}"
      Urls.new(web_url, tree_url)
    end
  end
end
