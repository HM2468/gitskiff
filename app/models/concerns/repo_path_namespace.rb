module RepoPathNamespace
  extend ActiveSupport::Concern

  # The "http(s)://<host>/" prefix of a URL on this instance. It is built from
  # Settings, so it lives here rather than in Gitskiff::Regex, which stays
  # loadable without the application (test/unit/regex_test.rb).
  HOSTS_URL_PREFIX = %r{^https?://(#{Settings.gitskiff['hosts'].map { |h| Regexp.escape(h) }.join('|')})/}

  def path_with_namespace
    namespace ? "#{namespace.complete_path}/#{path}" : path
  end

  def path_with_namespace_uri_encode
    return path_with_namespace unless path_with_namespace.include?('/')
    URI::DEFAULT_PARSER.escape(path_with_namespace, Regexp.new("[^#{URI::PATTERN::UNRESERVED}]"))
  end

  def path_with_downcase_namespace
    namespace ? "#{namespace.complete_path.downcase}/#{path}" : path
  end

  def path_with_name
    namespace ? "#{namespace.complete_path}/#{name}" : name
  end

  def old_path_with_namespace
    "#{namespace.path.downcase}/#{path_was}"
  end

  def path_with_old_namespace
    old_namespace = Namespace.find_by(id: namespace_id_was)
    old_namespace ? "#{old_namespace.path.downcase}/#{path}" : nil
  end

  def path_with_namespace_changed?
    self.path_changed? ||
      self.namespace_id_changed? ||
      self.team_id_changed?
  end

  def name_with_namespace
    @name_with_namespace ||= begin
                               "#{namespace.display_name rescue ' '}/#{name}"
                             end.html_safe
  end

  def name_without_top_namespace
    name_with_namespace.split('/')[1..-1].join('/')
  end

  def group_name_with_namespace
    @group_name_with_namespace ||= begin
                                     "#{namespace.display_complete_name rescue ' '}/#{name}"
                                   end.html_safe
  end

  def namespace_dir
    namespace.try(:path) || ''
  end

  def owner_path
    team_scoped? ? namespace.path : owner.namespace.path
  end

  def web_url
    [ Gitskiff.config.gitskiff.url, path_with_namespace ].join('/')
  end

  def team_web_url
    if team_id > 0
      "#{Settings.gitskiff.team_web_with_protocol}/#{namespace.path}"
    else
      Settings.gitskiff.host_with_protocol
    end
  end

  def collaborator_url
    if team_scoped?
      "#{Gitskiff.config.gitskiff.url}/#{namespace.path}/dashboard/members"
    else
      "#{Gitskiff.config.gitskiff.url}/profile/collaborators"
    end
  end

  def name_namespace_desc
    "#{self.name_with_namespace}: #{self.description}"
  end

  def name_with_desc
    "#{self.name}: #{self.description}"
  end

  module ClassMethods
    def find_by_id(id)
      find_by(id: id.to_i)
    end

    # The repository at a full path — its current address or a former one:
    # the namespace is resolved first (its current path, or a former one
    # through NsPathHistory), then the repository by path inside it, then
    # through RepoPathHistory for a path the repository has left. Four
    # indexed queries at most, no cache (docs/path_history.md).
    def find_with_namespace(repo_full_path)
      return nil if repo_full_path.blank?
      unless repo_full_path.include?('/')
        return where(path: repo_full_path, namespace_id: nil).last
      end

      segments = repo_full_path.tr('+', '.').split('/')
      find_repo_with_history(segments[0..-2].join('/'), segments.last)
    end

    def find_repo_with_history(namespace_path, repo_path)
      namespace = Namespace.find_by_path(namespace_path)
      return nil unless namespace

      find_by(namespace_id: namespace.id, path: repo_path) ||
        RepoPathHistory.repo_for(namespace.id, repo_path)
    end

    # A repository address is taken by a repository's current path or by a
    # former one its owner still holds as an alias
    def exists_same_path_with_namespace?(namespace_id, path)
      return if path.blank?

      exists?([ 'namespace_id = ? and path_new = ?', namespace_id, path.to_s ]) ||
        RepoPathHistory.taken?(namespace_id, path.to_s)
    end

    def exists_same_path_with_name?(namespace_id, name)
      return if name.blank?
      exists?([ 'namespace_id = ? and name_new = ?', namespace_id, name.to_s ])
    end

    def can_update_path_with_namespace?(namespace_id, path, repo_id)
      return if path.blank?

      where('namespace_id = ? and path_new = ?', namespace_id, path.to_s).where.not(id: repo_id.to_i).exists? ||
        RepoPathHistory.taken?(namespace_id, path.to_s, except_repo_id: repo_id.to_i)
    end

    def can_update_path_with_name?(namespace_id, name, repo_id)
      return if name.blank?
      where('namespace_id = ? and name_new = ?', namespace_id, name.to_s).where.not(id: repo_id.to_i).exists?
    end

    def url_to_repo(path_with_namespace)
      "#{Gitskiff.config.gitskiff.ssh_path_prefix}#{path_with_namespace}.git"
    end

    def find_by_url(url)
      return unless url =~ HOSTS_URL_PREFIX
      path_with_namespace = url.gsub(HOSTS_URL_PREFIX, '').gsub(/(\.git|\/)$/, '')
      Repo.find_with_namespace(path_with_namespace)
    end
  end
end
