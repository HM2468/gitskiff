# encoding: utf-8

module Repos
  # Builds a brand-new Repo (there's no existing repo to operate on at
  # construction time), so this inherits Service::Base rather than
  # Service::RepoBase — the latter's `repo`/`repository` accessors assume a
  # repo already exists and are never applicable here.
  class CreateService < Service::Base
    # team: isn't used by the only current caller (ReposController#create)
    # but is load-bearing for team-scoped creation flows: it lets
    # resolved_creator_id / validate_team_* attribute the repo to a
    # specific team member.
    def initialize(user, params, team: nil)
      @current_user = user
      @params = normalize_params(params)
      @team = team
    end

    def create
      build_repo
      validate_namespace
      return @repo unless @repo.errors.empty?

      validate_import
      return @repo unless @repo.errors.empty?

      apply_contest
      validate_team_visibility
      return @repo unless @repo.errors.empty?

      @repo.valid?
      return @repo unless @repo.errors.empty?

      persist_repo

      @repo
    end

    protected

    def init_repo
      return import_repository if @repo.import_url.present?

      create_git_repo_with_retry!
      @repo.reload_repository
      create_repo
    end

    def init_label
      return if @repo.labels.exists?

      now = Time.current
      rows = Label::DEFAULT_LABELS.map do |lbl|
        { repo_id: @repo.id, name: lbl[:name], color: lbl[:color],
          created_at: now, updated_at: now }
      end
      Label.insert_all(rows)
    end

    def validate_namespace
      namespace_path = repo_attributes[:namespace_path].presence || current_user.namespace&.complete_path
      namespace = Namespace.find_by(complete_path: namespace_path)

      unless namespace
        @repo.errors.add(:base, I18n.t('repos.errors.namespace_not_found'))
        return
      end

      validate_team_context_namespace(namespace)
      validate_namespace_permission(namespace)
      validate_repo_path(namespace)
      return unless @repo.errors.empty?

      @repo.namespace_id = namespace.id
      @repo.team_id = get_team_id(namespace) unless repo_attributes[:team_id].present?
    end

    # A public team repository needs Repo Admin and above (TeamPolicy#open_source!);
    # in a personal namespace the visibility is the creator's choice
    def validate_team_visibility
      return if @repo.team_id == 0

      if @repo.visibility_public? && !can?(current_user, :open_source, @repo.team)
        @repo.errors.add(:base, I18n.t('repos.errors.public_repo_not_allowed'))
      end
    end

    def get_team_id(namespace)
      namespace.team? ? namespace.entity_id : 0
    end

    def validate_import
      return if repo_attributes[:import_url].blank?

      limit = SystemSetting.get(:limits, :repo_import_daily_limit).to_i
      imports_today = Repo.where(creator_id: current_user.id)
                           .where.not(import_url: [ nil, '' ])
                           .where(created_at: Time.current.all_day)
                           .count
      return if imports_today < limit

      @repo.errors.add(
        :base,
        'The number of imported repositories exceeds %{count} on the current day, please try again later' % { count: limit }
      )
    end

    def import_repository
      url = @repo.oauth2_import_url.presence || @repo.import_url
      source_repo = Repo.find_by_url(url)
      if source_repo && can?(current_user, :download_code, source_repo)
        jid = Repository::ImportInternalJob.perform_later(@repo.id, source_repo.id, current_user.id).job_id
      else
        return @repo.set_fetch_error_message('host_error') if Gitskiff::UrlBlocker.forbidden_fetch_url?(url)

        authenticated_url = Gitskiff::HttpRequest.format_url(url, params[:user_sync_code], params[:password_sync_code])
        jid = Repository::ImportJob.perform_later(@repo.id, authenticated_url, current_user.id).job_id
      end
      @repo.repo_fetch_key_cache(url, jid)
      current_user.inc_remote_fetch_queue
    end

    def create_git_repo_with_retry!
      # Remove any stale git repository at the same disk path before creating,
      # since Gitaly silently reuses an existing path without resetting it.
      if @repo.repository.exists?
        @repo.repository.raw_repository.remove
        @repo.reload_repository
      end

      ex_origin = nil
      3.times do
        @repo.repository.create_repository(@repo.initial_branch)
        return
      rescue => ex
        ex_origin = ex
      end

      raise ex_origin.class, ex_origin.message
    end

    def create_repo
      actions = initial_commit_actions
      return if actions.blank?

      ref_name = "#{GitObject::BRANCH_REF_PREFIX}#{@repo.initial_branch}"

      @repo.repository.multi_action(
        current_user,
        message: 'Initial commit',
        ref_name:,
        actions:,
        remote_ip: params[:ip])

      @repo.discover_default_branch
      gitskiff_flow_init
    end

    def allowed_namespace?(user, namespace)
      user.can?(:create_repo, namespace)
    end

    def gitskiff_flow_init
      return if params[:model].blank?

      @gitskiff_flow = Gitskiff::GitskiffFlow.new
      @gitskiff_flow.create_or_update_gitskiff_flow_branch(
        params[:model],
        @repo,
        custom_branches
      )
    end

    def custom_branches
      branches = {}
      return branches if params[:model] != Gitskiff::GitskiffFlow::BRANCH_MODEL[:custom_model]

      Gitskiff::GitskiffFlow::BRANCH_TYPE.each do |type|
        next unless branch = params[type].presence
        next if branches.values.include?(branch)

        branches[type] = branch
      end
      branches
    end

    private

    def normalize_params(input)
      hash = input.respond_to?(:to_unsafe_h) ? input.to_unsafe_h : input.to_h
      hash.deep_symbolize_keys
    end

    def raw_repo_attributes
      @raw_repo_attributes ||= params.fetch(:repo, {}).dup
    end

    def repo_attributes
      @repo_attributes ||= raw_repo_attributes.except(:members, :repo_creator)
    end

    def build_repo
      attrs = repo_attributes.dup
      attrs[:creator_id] ||= resolved_creator_id
      # Enum raises ArgumentError on unknown values before validation runs,
      # so coerce user input here instead of relying on public_validate.
      attrs[:visibility] = 'private' unless Repo.visibilities.key?(attrs[:visibility].to_s)

      @repo = Repo.new(attrs)
      @repo.come_from = params[:come_from] if params[:come_from].present?
      @repo.branch_model = params[:model] if params[:model].present?
    end

    def resolved_creator_id
      return current_user.id if @team.blank? || raw_repo_attributes[:repo_creator].blank?

      @team.users.find_by(username: raw_repo_attributes[:repo_creator])&.id || current_user.id
    end

    def validate_team_context_namespace(namespace)
      return if @team.blank?
      return if namespace.team? && namespace.entity_id == @team.id
      return if namespace.user? && @team.member(namespace.owner).present?

      @repo.errors.add(:base, I18n.t('repos.errors.namespace_not_found'))
    end

    def validate_namespace_permission(namespace)
      return if allowed_namespace?(current_user, namespace)

      @repo.errors.add(:base, I18n.t('repos.errors.no_create_permission'))
    end

    def validate_repo_path(namespace)
      path = repo_attributes[:path].to_s

      validate_reserved_repo_path(path)
      return unless @repo.errors[:path].empty?

      validate_repo_path_format(path)
      return unless @repo.errors[:path].empty?

      validate_unique_repo_path(namespace, path)
    end

    def validate_reserved_repo_path(path)
      if reserved_repo_path_words.any? { |reserved| reserved.casecmp?(path) }
        @repo.errors.add(:path, ("'%{path}' is a reserved name and cannot be used" % { path: }))
      end

      Gitskiff::PathRegex::ILLEGAL_REPO_PATH_SUFFIXES.each do |suffix|
        @repo.errors.add(:path, ("Repository path cannot end with '%{suffix}'" % { suffix: })) if path.downcase.end_with?(suffix)
      end
    end

    def reserved_repo_path_words
      Gitskiff::PathRegex::ILLEGAL_REPO_PATH_WORDS | Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS
    end

    def validate_repo_path_format(path)
      @repo.errors.add(:path, Gitskiff::PathRegex::REPO_PATH_FORMAT_MESSAGE) unless Gitskiff::Regex::REPO_PATH.match?(path)
    end

    def validate_unique_repo_path(namespace, path)
      @repo.errors.add(:path, I18n.t('repos.errors.path_taken')) if Repo.exists_same_path_with_namespace?(namespace.id, path)
    end

    def apply_contest
      return if raw_repo_attributes[:from].blank?

      contest = Contest.find_by_identity(raw_repo_attributes[:from])
      return unless contest

      @repo.come_from = contest.identity
      @repo.visibility = contest.repo_public ? 'public' : 'private'
    end

    def persist_repo
      return unless @repo.save

      @repo.reload
      init_label
      init_repo
    rescue StandardError => ex
      cleanup_failed_repo(ex)
    end

    def cleanup_failed_repo(ex)
      Gitskiff::AppLogger.error("#{self.class.name}##{__method__} [#{@repo.path_with_namespace}]: #{ex.class}: #{ex.message}")
      @repo.destroy if @repo.persisted?
      @repo.errors.add(:base, 'Repository was not created because git repository initialization failed.')
    end

    def initial_commit_actions
      [].tap do |actions|
        add_readme(actions)
        add_ignore(actions)
        add_pull_request_template(actions)
      end
    end

    def add_ignore(actions)
      return if params[:ignore].blank? || params[:ignore] == 'no'

      path = GitObject::PathHelper.normalize_path!("#{params[:ignore]}.gitignore")
      File.open(File.join(Gitskiff.config.gitskiff.gitignore_path, path)) do |f|
        actions << { action: :create, file_path: '.gitignore', content: f.read }
      end
    end

    def add_readme(actions)
      return unless params[:readme].to_i == 1

      actions << { action: :create, file_path: 'README.md',
                   content: @repo.init_readme_content(params[:getlocal].presence || I18n.locale.to_s) }
    end

    def add_pull_request_template(actions)
      return unless params[:pull_request_template].to_i == 1

      locale = SystemTemplates.locale_for(params[:getlocal].presence || I18n.locale)
      path   = "PULL_REQUEST.#{locale}.md"

      actions << { action: :create, file_path: ".gitskiff/#{path}",
                   content: SystemTemplates.fetch(TeamTemplate::KIND_PULL_REQUEST, locale:) }
    end
  end
end
