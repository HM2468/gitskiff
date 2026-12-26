# frozen_string_literal: true

module Admin
  # Every code repository on the instance (knowledge-base spaces are not code
  # repos and are left out). Repositories admins archive, change visibility,
  # transfer and delete them here, whoever owns them: the panel bit is the
  # permission, so the repo policies are not asked. Transfer is also how a
  # repo changes owner: the owner of the target namespace owns it afterwards.
  # Admins also back a repository up or restore it from its latest backup
  # (RepoBackups::ManualRun). Every change is written to the danger operation log.
  class ReposController < BaseController
    panel :repositories

    VISIBILITIES = %w[public private].freeze
    STATES       = %w[active archived].freeze
    KINDS        = %w[personal team].freeze

    before_action :set_repo, except: :index

    def index
      @visibility = params[:visibility].presence_in(VISIBILITIES)
      @state      = params[:state].presence_in(STATES)
      @kind       = params[:kind].presence_in(KINDS)
      @q          = params[:q].to_s.strip
      @repos = filtered_repos.includes(:namespace, :creator).order(created_at: :desc)
                             .page(page_param).per(per_page_param(default: PAGE_SIZE_LG))
    end

    def show
      @backup = RepoBackup.find_by(repo_id: @repo.id)
      @backup_busy = RepoBackups::ManualRun.busy?(@repo)
      @manual_run = RepoBackups::ManualRun.status(@repo.id)
    end

    def backup
      start_manual_run('backup')
    end

    def restore
      return name_mismatch unless params[:confirm_name] == @repo.path_with_namespace
      unless RepoBackup.find_by(repo_id: @repo.id)&.latest_backup_id
        return redirect_to(admin_repo_path(@repo.id), alert: t('admin.repos.flash.no_backup'))
      end

      start_manual_run('restore')
    end

    def visibility
      visibility = params.require(:repo)[:visibility]
      result = Repos::Settings::UpdateVisibilityService.new(@repo, current_user, visibility:).call
      return redirect_to(admin_repo_path(@repo.id), alert: result.message) unless result.success?

      log "sets the visibility of #{@repo.path_with_namespace} to #{@repo.visibility}"
      redirect_to admin_repo_path(@repo.id), notice: t('admin.repos.flash.visibility', name: @repo.path_with_namespace)
    end

    def archive
      archived = ActiveModel::Type::Boolean.new.cast(params.require(:repo)[:archived])
      result = Repos::Settings::UpdateArchiveService.new(@repo, current_user, archived:).call
      return redirect_to(admin_repo_path(@repo.id), alert: result.message) unless result.success?

      log "#{archived ? 'archives' : 'unarchives'} #{@repo.path_with_namespace}"
      redirect_to admin_repo_path(@repo.id),
                  notice: t("admin.repos.flash.#{archived ? 'archived' : 'unarchived'}", name: @repo.path_with_namespace)
    end

    def transfer
      return name_mismatch unless params[:confirm_name] == @repo.path_with_namespace

      target = Namespace.find_by(complete_path: params[:target_namespace].to_s.strip)
      return redirect_to(admin_repo_path(@repo.id), alert: t('repos.transfer.errors.namespace_missing')) if target.nil?
      return redirect_to(admin_repo_path(@repo.id), alert: t('admin.repos.flash.same_namespace')) if target.id == @repo.namespace_id

      from = @repo.path_with_namespace
      Repos::Transfer::TransferService.new.transfer(@repo, target, current_user.id,
        msg: "Transfer(admin): user #{current_user.username} moves #{from} to #{target.complete_path}")
      redirect_to admin_repo_path(@repo.id), notice: t('admin.repos.flash.transferred', name: from, target: target.complete_path)
    rescue Repos::Transfer::TransferService::TransferError => e
      redirect_to admin_repo_path(@repo.id), alert: e.message
    end

    def destroy
      return name_mismatch unless params[:confirm_name] == @repo.path_with_namespace

      name = @repo.path_with_namespace
      result = Repos::DestroyService.new(@repo, current_user, request:, authorized: true).call
      return redirect_to(admin_repo_path(@repo.id), alert: result.message) unless result.success?

      log "deletes #{name}"
      redirect_to admin_repos_path, notice: t('admin.repos.flash.deleted', name:)
    end

    private

    def code_repos
      Repo.all
    end

    def filtered_repos
      repos = code_repos
      repos = repos.where(visibility: @visibility) if @visibility
      repos = repos.where(archived: @state == 'archived') if @state
      repos = @kind == 'team' ? repos.where('repos.team_id > 0') : repos.where(team_id: [ 0, nil ]) if @kind
      return repos if @q.blank?

      pattern = "%#{Repo.sanitize_sql_like(@q)}%"
      repos.joins(:namespace)
           .where('repos.name ILIKE :p OR repos.path ILIKE :p OR namespaces.complete_path ILIKE :p', p: pattern)
    end

    def set_repo
      @repo = code_repos.find_by(id: params[:id]) || render_404
    end

    def start_manual_run(action)
      name = @repo.path_with_namespace
      unless RepoBackups::ManualRun.start(@repo, action, user: current_user)
        return redirect_to(admin_repo_path(@repo.id), alert: t('admin.repos.flash.backup_busy', name:))
      end

      log "starts a manual #{action} of #{name}"
      redirect_to admin_repo_path(@repo.id), notice: t("admin.repos.flash.#{action}_queued", name:)
    end

    def name_mismatch
      redirect_to admin_repo_path(@repo.id), alert: t('repos.settings.danger.name_mismatch')
    end

    def log(action)
      Gitskiff::DangerOperationLogger.info("Admin repos: user #{current_user.username} #{action}")
    end
  end
end
