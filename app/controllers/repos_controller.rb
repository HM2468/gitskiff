# frozen_string_literal: true

class ReposController < RepoResourceController
  NEW_ACTIONS = [ :new, :create, :check_path ].freeze

  skip_before_action :load_repo,            only: NEW_ACTIONS
  skip_before_action :load_repository,      only: NEW_ACTIONS
  skip_before_action :check_content_review, only: NEW_ACTIONS
  skip_before_action :set_repo_nav_counts,  only: NEW_ACTIONS
  skip_after_action  :release_resource,     only: NEW_ACTIONS

  before_action :authenticate_user!, only: NEW_ACTIONS

  # GET /repos/check_path?namespace_path=xxx&path=yyy
  def check_path
    namespace_path = params[:namespace_path].to_s.strip
    path           = params[:path].to_s.strip

    if path.blank?
      return render json: { available: false, message: t('repos.new.path_blank') }
    end

    namespace = Namespace.find_by(complete_path: namespace_path)
    unless namespace
      return render json: { available: false, message: t('repos.new.namespace_not_found') }
    end

    unless current_user.can?(:create_repo, namespace)
      return render json: { available: false, message: t('repos.errors.no_create_permission') }
    end

    if (path_error = Repo.path_errors(path).first)
      return render json: { available: false, message: path_error }
    end

    if Repo.exists_same_path_with_namespace?(namespace.id, path)
      render json: { available: false, message: t('repos.new.path_taken') }
    else
      render json: { available: true, message: t('repos.new.path_available') }
    end
  end

  # GET /repos/new[?namespace_path=xxx]
  def new
    @repo = Repo.new(visibility: 'private')
    load_new_repo_options
  end

  # POST /repos
  def create
    rp = repo_params.to_h
    rp[:name] = rp[:path] if rp[:name].blank?
    svc_params = {
      repo:       rp,
      readme:     params[:readme].present? ? '1' : nil,
      ignore:     params[:ignore].presence,
      getlocal:   I18n.locale.to_s
    }.compact
    @repo = Repos::CreateService.new(current_user, svc_params).create
    if @repo.persisted?
      redirect_to repo_path(@repo.namespace.path, @repo.path)
    else
      flash.now[:alert] = @repo.errors[:base].first if @repo.errors[:base].any?
      load_new_repo_options
      render :new, status: :unprocessable_entity
    end
  end

  private

  def load_new_repo_options
    @namespaces = creatable_namespaces
    # Preselect the requested owner (from the namespace repo list, or the
    # submitted form on re-render); fall back to the personal namespace.
    selected_path = params.dig(:repo, :namespace_path).presence || params[:namespace_path]
    @selected_namespace = @namespaces.find { |ns| ns.complete_path == selected_path } || current_user.namespace
    @gitignore_options = Repos::GitignoreOptionsService.call
    # Owners where the public visibility is offered: the personal namespace
    # always, a team with Repo Admin and above (TeamPolicy#open_source!)
    @open_source_paths = @namespaces.filter_map do |namespace|
      next namespace.complete_path unless namespace.team?

      namespace.complete_path if current_user.can?(:open_source, namespace.team)
    end
  end

  def creatable_namespaces
    namespaces = [ current_user.namespace ] + current_user.teams.includes(:namespace).filter_map(&:namespace)
    namespaces.compact.uniq(&:id).select { |namespace| current_user.can?(:create_repo, namespace) }
  end

  def repo_params
    params.require(:repo).permit(:name, :path, :description, :visibility, :namespace_id,
                                 :namespace_path, :initialize_with_readme, :default_branch)
  end
end
