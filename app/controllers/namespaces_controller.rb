# frozen_string_literal: true

class NamespacesController < ApplicationController
  before_action :set_namespace, only: :update
  before_action :authorize_namespace_owner!, only: :update

  # GET /namespaces — the header's namespace switcher list: the viewer's own
  # namespace first, then their teams (FlyoutMenus#workspaces, the rows of the
  # Workspaces menu too)
  def index
    namespaces = flyout_menus.workspaces
    html = render_to_string(
      partial: 'shared/namespace_dropdown_list',
      locals: { namespaces:, mode: :link, avatar_size: :sm, selected_path: params[:current] },
      formats: [ :html ]
    )

    legacy_namespaces = namespaces.map do |namespace|
      path = namespace.is_a?(Team) ? namespace.complete_path.presence || namespace.path : namespace.username
      kind = namespace.is_a?(Team) ? 'team' : 'user'

      {
        name:      namespace.name.presence || path,
        kind:,
        avatar:    render_to_string(partial: 'shared/avatar', locals: { subject: namespace, size: :sm }, formats: [ :html ]),
        dashboard: kind == 'team' ? team_home_path(path) : user_workspaces_path(path)
      }
    end

    render json: { html:, namespaces: legacy_namespaces }
  end

  # GET /namespaces/repos — repo switcher list for the repo header dropdown:
  # the recently updated repositories of a namespace, or those matching the
  # search query (name or path) when the switcher's search box is filled
  def repos
    namespace = Namespace.find(params[:namespace_id])
    repos = switcher_repo_scope(namespace).recently_updated_first
    if (query = params[:q].to_s.strip).present?
      pattern = "%#{Repo.sanitize_sql_like(query)}%"
      repos = repos.where('repos.name ILIKE :q OR repos.path ILIKE :q', q: pattern)
    end
    repos = repos.limit(PAGE_SIZE_ML)
    html = render_to_string(
      partial: 'shared/repo_dropdown_list',
      locals: { repos:, selected_path: params[:current].to_s },
      formats: [ :html ]
    )

    render json: { html: }
  end

  # GET /namespaces/:available
  def available
    ns = params[:ns].to_s.strip
    available, message, code =
      if ns.blank?
        [ false, 'Address cannot be empty', Namespace::PATH_ERROR_CODE[:path_blank] ]
      elsif !Gitskiff::Regex::FRONT_PATH.match?(ns)
        [
          false,
          'The address only allows letters, numbers, underscores (_), hyphens (-), at least 2 characters long, must start with a letter, and cannot end with a special character.',
          Namespace::PATH_ERROR_CODE[:path_format]
        ]
      elsif Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS.include?(ns.downcase) || Namespace.path_taken?(ns)
        [ false, 'Address already exists', Namespace::PATH_ERROR_CODE[:path_existed] ]
      else
        [ true, 'Address valid', Namespace::PATH_ERROR_CODE[:valid_path] ]
      end

    render json: {
      available:,
      message:,
      code:
    }
  end

  # PUT /namespaces/:id/update
  def update
    if @namespace.update(namespace_params)
      flash[:notice] = t('profiles.initial_branch.updated')

      respond_to do |format|
        format.html { redirect_back fallback_location: dashboard_path_for }
        format.json do
          render json: {
            id:             @namespace.id,
            initial_branch: @namespace.initial_branch
          }
        end
      end
    else
      flash[:alert] = @namespace.errors.full_messages.to_sentence

      respond_to do |format|
        format.html { redirect_back fallback_location: dashboard_path_for }
        format.json { render json: { errors: @namespace.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  private

  # Repos under one namespace the viewer may list in the switcher: the team
  # member scope for team namespaces (public fallback for non-members), all
  # repos for the viewer's own namespace, and public + direct-membership
  # repos for someone else's personal namespace.
  def switcher_repo_scope(namespace)
    return namespace.repos if current_user.super_admin?

    if namespace.team?
      begin
        return TeamPolicy::Scope.new(current_user, namespace.team).resolve_repos
      rescue TeamPolicy::Scope::ScopeError
        return namespace.repos.visibility_public
      end
    end
    return namespace.repos if namespace.owner_id == current_user.id

    member_repo_ids = current_user.repo_members.select(:repo_id)
    namespace.repos.visibility_public.or(namespace.repos.where(id: member_repo_ids))
  end

  def set_namespace
    @namespace = Namespace.find(params[:id])
  end

  def authorize_namespace_owner!
    return if current_user&.super_admin?
    return if @namespace.owner_id == current_user.id
    return if @namespace.team? && @namespace.team.setting_scope_allowed?(current_user, :general)

    render_403
  end

  def namespace_params
    params.permit(:initial_branch)
  end
end
