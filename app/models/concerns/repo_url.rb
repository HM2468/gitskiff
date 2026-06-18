module RepoUrl
  # require path_with_namespace

  def url_for_protocol(protocol = 'http', get_host = Gitskiff.config.gitskiff.ssh_host, get_host_url = Gitskiff.config.gitskiff.url)
    protocol ||= 'http'

    case protocol
    when 'git'
      git_url_to_repo(get_host_url)
    when 'ssh'
      ssh_url_to_repo(get_host)
    else
      http_url_to_repo(get_host_url)
    end
  end

  def http_url_to_repo(host_url = Gitskiff.config.gitskiff.url)
    http_url = [ host_url, '/', path_with_namespace, '.git' ].join
    http_url.gsub!(/^https?/, 'https') if Gitskiff.config.gitskiff.use_https.present?
    http_url
  end

  def git_url_to_repo(host_url = Gitskiff.config.gitskiff.url)
    [ host_url.gsub(/https?/, 'git'), '/', path_with_namespace, '.git' ].join
  end

  def ssh_url_to_repo(host_url = Gitskiff.config.gitskiff.ssh_host)
    Repo.url_to_repo(path_with_namespace).sub!(Gitskiff.config.gitskiff.ssh_host, host_url)
  end
end
