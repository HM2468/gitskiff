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

  def repo_record_path_history
    return unless ResourcePathHistories::RepoPathHistory.redirect_enabled_for_repo?(id)

    history_paths = repo_set_history_paths
    ResourcePathHistories::RepoPathHistory.record_repo_paths(history_paths)
  rescue => e
    Gitskiff::AppLogger.warn "Recording repo path history unsuccessful. #{e.message}"
  end

  def repo_set_history_paths
    prev_changes = previous_changes.with_indifferent_access
    previous_space_path = repo_prev_space_path(prev_changes)
    previous_repo_path_val = repo_prev_repo_path(prev_changes)

    history_paths = []
    if previous_space_path.present? && previous_repo_path_val.present?
      history_paths << { repo_id: id, belongs_namespace_path: previous_space_path, used_path: previous_repo_path_val }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    elsif previous_space_path.present?
      history_paths << { repo_id: id, belongs_namespace_path: previous_space_path, used_path: path }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    elsif previous_repo_path_val.present?
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: previous_repo_path_val }
      history_paths << { repo_id: id, belongs_namespace_path: namespace.path, used_path: path }
    end
    history_paths
  end

  def repo_prev_repo_path(prev_changes)
    return '' if prev_changes.nil? || !prev_changes.has_key?(:path)
    previous_path = prev_changes[:path]&.first
    current_path = prev_changes[:path]&.last
    (previous_path.present? && previous_path != current_path) ? previous_path : ''
  end

  def repo_prev_space_path(prev_changes)
    return '' if prev_changes.nil? || !prev_changes.has_key?(:namespace_id)
    previous_space_id = prev_changes[:namespace_id]&.first&.to_i
    space_id = prev_changes[:namespace_id]&.last&.to_i
    return Namespace.find_by(id: previous_space_id)&.path if previous_space_id > 0 && previous_space_id != space_id
    ''
  end

  module ClassMethods
    def find_by_id(id)
      find_by(id: id.to_i)
    end

    def find_with_namespace(repo_full_path)
      return nil if repo_full_path.blank?
      if repo_full_path.include?('/')
        repo_full_path = repo_full_path.tr('+', '.')
        repo_full_path = repo_full_path.split('/')

        repo_path = repo_full_path.pop
        namespace_full_path = repo_full_path.join('/')
        find_repo_with_history(namespace_full_path, repo_path, 0)
      else
        where(path: repo_full_path, namespace_id: nil).last
      end
    end

    def has_repo_namespace?(space_path, repo_path, namespace)
      return true if space_path.present? && namespace&.complete_path&.downcase == space_path&.downcase

      ResourcePathHistories::RepoPathHistory.valid_history_repo_path?(space_path, repo_path)
    end

    def find_repo_with_history(namespace_path, repo_path, invoke_count)
      return nil if invoke_count > 1
      invoke_count = invoke_count + 1

      namespace = Namespace.find_by_path(namespace_path)
      return nil unless namespace

      return nil unless has_repo_namespace?(namespace_path, repo_path, namespace)

      repo = find_by(namespace_id: namespace.id, path: repo_path)
      return repo unless repo.nil?

      repo_history_path = ResourcePathHistories::RepoPathHistory.get_real_path_by_history(namespace_path, repo_path)
      return nil unless ResourcePathHistories::RepoPathHistory.valid_repo_history?(repo_history_path)

      reloaded_repo_path = repo_history_path[:used_path]
      repo = find_by(namespace_id: namespace.id, path: reloaded_repo_path)
      return repo if repo.present?

      reloaded_space_path = repo_history_path[:belongs_namespace_path]
      find_repo_with_history(reloaded_space_path, reloaded_repo_path, invoke_count)
    end

    def exists_same_path_with_namespace?(namespace_id, path)
      return if path.blank?
      exists?([ 'namespace_id = ? and path_new = ?', namespace_id, path.to_s ])
    end

    def exists_same_path_with_name?(namespace_id, name)
      return if name.blank?
      exists?([ 'namespace_id = ? and name_new = ?', namespace_id, name.to_s ])
    end

    def can_update_path_with_namespace?(namespace_id, path, repo_id)
      return if path.blank?
      where('namespace_id = ? and path_new = ?', namespace_id, path.to_s).where.not(id: repo_id.to_i).exists?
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
