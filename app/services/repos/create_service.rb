# encoding: utf-8

module Repos
  class CreateService < ApplicationService
    attr_accessor :repo, :current_user, :params

    def initialize(user, params, repo = nil, team = nil, set_config = {})
      @current_user, @params = user, params.dup
      @syn_imported = @params[:imported].nil? ? false : true
      @distributed = params[:distributed].present?
      @repo = repo
      @set_config = set_config
      @team = team
    end

    def create
      @members = params[:repo].delete(:members)
      repo_creator = params[:repo].delete(:repo_creator)

      if @team.present?
        if repo_creator.present?
          params[:repo][:creator_id] = @team.users.find_by_username(repo_creator).try(:id)
        end
      end
      params[:repo][:creator_id] ||= current_user.id

      if @team.present? && params[:repo][:project_ids].is_a?(Array)
        params[:repo][:project_ids] = params[:repo][:project_ids].map(&:to_i) & @team.projects_by_user(current_user).pluck(:id)
      else
        params[:repo].delete(:project_ids)
      end

      @repo = Repo.new(params[:repo])
      @repo.come_from = params[:come_from] if params[:come_from].present?
      @repo.model = params[:model] if params[:model].present?
      invalid_namespace
      return @repo unless @repo.errors.empty?
      check_import
      check_template if @repo.in_team?
      return @repo unless @repo.errors.empty?
      check_team_params
      return @repo unless @repo.errors.empty?
      set_contest
      @repo.valid?
      return @repo unless @repo.errors.empty?

      if @repo.save
        @repo.reload
        ActiveRecord::Base.transaction do
          repo_langage_tag
          init_label
          add_member
        end
        init_repo
        update_statistic
      end

      @repo
    end

    def init_repo
      return import_repository if @repo.import_url.present?
      return fetch_template if @repo.in_team? && @repo.template
      create_git_repo_with_retry!
      @repo.reload_repository
      create_repo
    rescue => ex
      Gitskiff::AppLogger.error("#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}")
    end

    protected

    def add_member
      @repo.team(true) << [ @repo.creator, UsersRepo::MASTER ]
      # @repo.users_repos.create(repo_access: UsersRepo::MASTER, user: @repo.creator)

      if @repo.in_team?
        added_member_ids = [ @repo.creator.id ]

        if params[:import_project_users].present? && ProjectRepoRef.project_ids_set_with_cache(@repo.id).present?
          @repo.projects.joins(:project_user_refs).where('"project_user_refs".user_id not in (?)', added_member_ids).pluck(:user_id).uniq.each do |user_id|
            @repo.team(true) << [ user_id, UsersRepo::DEVELOPER ]
            notifying_users(user_id, @repo)
            added_member_ids << user_id
          end
        end

        if @members.present?
          flag = @members.is_a?(Array) && @members[0].is_a?(Integer) ? 'id' : 'username'
          @repo.team.users.where({ flag => @members }).where('"users".id not in (?)', added_member_ids).each do |user|
            @repo.team(true) << [ user, UsersRepo::DEVELOPER ]
            notifying_users(user, @repo)
            added_member_ids << user.id
          end
        end

      end
    end

    def init_label
      if @repo.labels.count == 0
        # create default tickets's label
        Label::DEFAULT_LABEL.values.each do |default_label|
          @repo.labels.create(name: default_label[:name], color: default_label[:color])
        end
      end
    end

    def set_contest
      return if params[:repo][:from].blank?
      contest = Contest.find_by_identity(params[:repo].delete(:from))

      if contest
        @repo.come_from = contest.identity
        @repo.visibility = contest.repo_public ? 'public' : 'private'
      end
    end

    def invalid_namespace
      namespace_path = params[:repo][:namespace_path] || current_user.namespace.path
      namespace = Namespace.find_by(complete_path: namespace_path)

      if namespace.nil?
          @repo.errors.add(:namespace_path, ('Repository namespace: %{namespace_path} does not exist, please modify the repository namespace.' % { namespace_path: }))
          return
      end

      if @team.present? && namespace.team_id != @team.id
        if Watchdog.feature_enabled?(:repo, :personal_namespace)
          @repo.errors.add(:namespace_path, ('Repository namespace: %{namespace_path} does not exist, please modify the repository namespace.' % { namespace_path: })) && return unless @team.member(namespace.owner).present?
        else
          @repo.errors.add(:namespace_path, ('Repository namespace: %{namespace_path} does not exist, please modify the repository namespace.' % { namespace_path: }))
          return
        end
      end

      unless allowed_namespace?(current_user, namespace)
        @repo.errors.add(:namespace_path, ('You do not have permission to create a repository in namespace: %{namespace_path}. Please modify the repository namespace.' % { namespace_path: }))
        return
      end

      if Repo.exists_same_path_with_namespace?(namespace.id, params[:repo][:path])
        @repo.errors.add(:base, 'An identical address repository already exists (case insensitive)')
        return
      end

      if Repo.exists_same_path_with_name?(namespace.id, params[:repo][:name])
        @repo.errors.add(:base, 'A repository with the same name already exists (case insensitive)')
        return
      end

      @repo.namespace_id = namespace.id
      @repo.team_id = get_team_id(namespace) unless params[:repo][:team_id].present?
    end

    def check_team_params
      return if @repo.team_id == 0
      if @repo.visibility_public? && @team.present? && !can?(current_user, :global_open_source_repo, @team)
        @repo.errors.add(:base, 'Only team administrators can create public repositories')
        nil
      end
    end

    def get_team_id(namespace)
      case namespace.type
      when 'Team'
        namespace.id
      else
        0
      end
    end

    def check_import
      return if params[:repo][:import_url].blank?

      @repo.validate_import_repo_size

      if params[:repo][:import_url].match(Gitskiff::Regex.ban_import_hosts) && !Namespace.belong_to_charged_team?(params[:repo][:namespace_path])
        @repo.errors.add(:base, 'Gitskiff Pro Lite is not allowed to import repositories within the site, please use the fork repository function.')
      elsif current_user.remote_fetch_queue >= Settings.gitskiff['git_remote_fetch_queue'].to_i && !current_user.reliable?
        @repo.errors.add(:base, ('The number of forked or imported repositories exceeds %{count} on the current day, please try again later' % { count: Settings.gitskiff['git_remote_fetch_queue'] }))
      end
    end

    def check_template
      return unless @repo.template && @repo.template_enabled

      if !@repo.template.default_branch?
        @repo.errors.add(:base, 'Invalid repository template')
      elsif @repo.template.empty_repo?
        @repo.errors.add(:base, 'Template repository is an empty repository')
      elsif !can?(current_user, :download_code, @repo.template)
        @repo.errors.add(:base, ('User does not have permission to pull %{identity} repository template' % { identity: @repo.template.name_with_namespace }))
      elsif (@repo.team && !@repo.team.repos.exists?(@repo.template.id)) || !@repo.namespace.repos.exists?(@repo.template.id)
        @repo.errors.add(:base, 'Initialize the repository with a repository template, and the')
      end
    end

    def import_repository
      url = @repo.oauth2_import_url.presence || @repo.import_url
      return @repo.set_fetch_error_message('host_error') if Gitskiff::UrlBlocker.forbidden_fetch_url?(url)

      if (source_repo = Repo.find_by_url(url)) && can?(current_user, :download_code, source_repo)
        jid = RepositoryImportInternalWorker.perform_async(@repo.id, source_repo.id, current_user.id)
      else
        authenticated_url = Gitskiff::HttpRequest.format_url(url, params[:user_sync_code], params[:password_sync_code])
        jid = RepositoryImportWorker.perform_async(@repo.id, authenticated_url, @set_config, current_user.id)
      end
      @repo.repo_fetch_key_cache(url, jid)
      current_user.inc_remote_fetch_queue
    end

    def fetch_template
      jid = RepositoryTemplateWorker.perform_async(@repo.id, !params[:normal_refs], current_user.id, params[:demo_repo])
      @repo.repo_fetch_key_cache(@repo.template.http_url_to_repo, jid)
    end

    def create_git_repo_with_retry!
      ex_origin = nil

      3.times do |count|
        @repo.repository.create_repository(@repo.get_initial_branch)
        return
      rescue => ex
        # use sentry here
        ex_origin = ex
      end

      raise ex_origin.class, ex_origin.message
    end

    def create_repo
      @actions = []
      add_readme
      add_ignore
      add_ticket_template
      add_pull_request_template
      add_education_example
      return if @actions.blank?
      ref_name = "#{Gitskiff::Git::BRANCH_REF_PREFIX}#{@repo.get_initial_branch}"

      @repo.repository.multi_action(
        current_user,
        message: 'Initial commit',
        ref_name:,
        actions: @actions,
        remote_ip: params[:ip] || current_user.current_sign_in_ip)

      @repo.discover_default_branch
      gitskiff_flow_init
    rescue Exception => ex
      Gitskiff::AppLogger.error "##{Time.now}# create_service.rb ##{@repo.path_with_namespace}#, create, get files: ignore, error:#{ex.message}"
    end

    def repo_langage_tag
      repo_tag = if params[:language].to_i != 0
                      RepoTag.find_by(id: params[:language])
                 elsif params[:language_name].present?
                      RepoTag.find_by_name(params[:language_name])
                 end

      if repo_tag
        @repo.repo_tag_refs.create(repo_tag_id: repo_tag.id)
        @repo.update_column(:lang_id, repo_tag.id)
      end
    end

    def allowed_namespace?(user, namespace)
      user.can?(:create_repo, namespace)
    end

    def update_statistic
      if @repo.in_team? && !@repo.empty_repo?
        date = @repo.created_at.to_s(:date_consec)
        RepoStatistic.commit_statistics_add(@repo.team_id, @repo.id, date)
        UserStatistic.commit_statistics_add(@repo.team_id, @repo.creator_id, @repo.id, date)
      end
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

    def add_ignore
      return if params[:ignore].blank? || params[:ignore] == 'no'

      path = Gitskiff::Git::PathHelper.normalize_path!("#{params[:ignore]}.gitignore")
      File.open(File.join(Gitskiff.config.gitskiff.gitignore_path, path)) do |f|
        @actions << { action: :create, file_path: '.gitignore', content: f.read }
      end
    end

    def add_readme
      return unless [ 1, 2 ].include?(params[:readme].to_i)
      if params[:readme].to_i == 1
        lang = params[:getlocal] == 'en' ? 'zh-CN' : params[:getlocal]
        @actions << { action: :create, file_path: 'README.md', content: @repo.init_readme_content(lang) }
        @actions << { action: :create, file_path: 'README.en.md', content: @repo.init_readme_content('en') }
      elsif params[:readme].to_i == 2
        @actions << { action: :create, file_path: 'README.md', content: @repo.init_team_readme_content }
      end
    end

    def add_ticket_template
      return unless params[:ticket_template].to_i == 1

      path = "TICKET_TEMPLATE.#{params[:getlocal]}.md"
      File.open(Rails.root.join('.gitskiff', path)) do |f|
        @actions << { action: :create, file_path: ".gitskiff/#{path}", content: f.read }
      end
    end

    def add_pull_request_template
      return unless params[:pull_request_template].to_i == 1

      temp_path = "PULL_REQUEST_TEMPLATE_FOR_OTHERS.#{params[:getlocal]}.md"
      path = "PULL_REQUEST_TEMPLATE.#{params[:getlocal]}.md"

      File.open(Rails.root.join('.gitskiff', temp_path)) do |f|
        @actions << { action: :create, file_path: ".gitskiff/#{path}", content: f.read }
      end
    end

    def add_education_example
      return unless params[:education_example_repo].present?

      File.open(Rails.root.join('public', 'education_repo_1.md')) do |f|
        @actions << { action: :create, file_path: 'example_repo.c', content: f.read }
      end
    end

    def notifying_users(target_user, destination)
      target_user = User.find_by(id: target_user) if target_user.is_a?(Integer)
      message_params = {
        from_user_id: current_user.id,
        to_user_id: target_user.id,
        message_type: UserMessage::TEAM_INVITATION,
        content: notification_message(target_user, destination, 'no_confirm', inviter: current_user.name).html_safe
      }
      UserMessage.create(message_params)
    end
  end
end
