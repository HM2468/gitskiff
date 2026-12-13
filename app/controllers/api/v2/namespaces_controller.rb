# frozen_string_literal: true

# Namespaces are the single entry point of API v2: the user's own namespace
# plus every team they belong to. Repos are listed per namespace, whether the
# owner is a user or a team.
class Api::V2::NamespacesController < Api::V2::BaseController
  include Api::V2::NamespaceScoped

  skip_before_action :load_namespace, only: :index

  requires_scope 'user:read', only: %i[index show]
  requires_scope 'repo:read', only: :repos
  requires_scope 'repo:write', only: :create_repo

  KINDS           = %w[user team].freeze
  VISIBILITIES    = %w[all public private].freeze
  REPO_SORTS      = { 'name' => 'repos.name', 'created' => 'repos.created_at',
                      'updated' => 'repos.updated_at', 'pushed' => 'repos.last_push_at' }.freeze
  SORT_DIRECTIONS = %w[asc desc].freeze
  REPO_VISIBILITIES = %w[private public].freeze

  # GET /api/v2/namespaces
  def index
    kind = params[:kind].presence
    return invalid_enum(:kind, KINDS) if kind && KINDS.exclude?(kind)

    namespaces = Namespace.where(kind: 'user', entity_id: current_user.id)
                          .or(Namespace.where(kind: 'team', entity_id: current_user.accessible_teams.select(:id)))
    namespaces = namespaces.where(kind:) if kind
    namespaces = namespaces.includes(:user, :team)
                           .order(Arel.sql("CASE namespaces.kind WHEN 'user' THEN 0 ELSE 1 END"), :complete_path)

    render_collection(namespaces, as: :namespace, context: { team_roles: })
  end

  # GET /api/v2/namespaces/:namespace_path
  def show
    render_resource(@namespace, as: :namespace, with_traits: :detail, context: { team_roles: })
  end

  # GET /api/v2/namespaces/:namespace_path/repos
  def repos
    visibility = params[:visibility].presence || 'all'
    return invalid_enum(:visibility, VISIBILITIES) if VISIBILITIES.exclude?(visibility)

    sort = params[:sort].presence || 'name'
    return invalid_enum(:sort, REPO_SORTS.keys) unless REPO_SORTS.key?(sort)

    direction = params[:direction].presence || (sort == 'name' ? 'asc' : 'desc')
    return invalid_enum(:direction, SORT_DIRECTIONS) if SORT_DIRECTIONS.exclude?(direction)

    repos = readable_repos
    repos = repos.where(visibility:) unless visibility == 'all'
    if params[:search].present?
      repos = repos.where('repos.name ILIKE :q OR repos.path ILIKE :q', q: "%#{Repo.sanitize_sql_like(params[:search].strip)}%")
    end
    repos = repos.reorder(Arel.sql("#{REPO_SORTS.fetch(sort)} #{direction} NULLS LAST"), 'repos.id')

    render_collection(repos.includes(namespace: [ :team, :user ]), as: :repo)
  end

  # POST /api/v2/namespaces/:namespace_path/repos
  # Same service and permission as the Web "new repository" form. A public
  # repository in a team needs Repo Admin and above (TeamPolicy#open_source!)
  def create_repo
    return forbidden unless current_user.can?(:create_repo, @namespace)

    path = params[:path].to_s.strip
    return validation_failed('path is required', { path: [ 'is missing' ] }) if path.blank?

    visibility = params[:visibility].presence || 'private'
    return invalid_enum(:visibility, REPO_VISIBILITIES) if REPO_VISIBILITIES.exclude?(visibility)
    return forbidden if visibility == 'public' && @namespace.team? && !current_user.can?(:open_source, @namespace.team)

    repo = ::Repos::CreateService.new(current_user, {
      repo:     { path:, name: params[:name].presence || path, description: params[:description],
                  visibility:, namespace_path: @namespace.complete_path },
      readme:   ActiveModel::Type::Boolean.new.cast(params[:readme]) ? '1' : nil,
      getlocal: I18n.locale.to_s
    }).create
    return repo_validation_failed(repo) unless repo.persisted?

    render_created(repo, as: :repo, location: api_v2_repo_url(namespace_path: repo.namespace.complete_path, repo_path: repo.path))
  end

  private

  def repo_validation_failed(repo)
    details = repo.errors.to_hash.transform_keys { |k| k == :base ? :repo : k }
    validation_failed(repo.errors.full_messages.first || 'Repository could not be created', details)
  end

  # Repos under @namespace the current user can read, using the same scopes as
  # the Web namespace pages
  def readable_repos
    if @namespace.team?
      ::Repos::ListService.new(current_user, @namespace.team).base_scope
    elsif @namespace.entity_id == current_user.id
      current_user.personal_repos
    else
      Repo.in_namespace(@namespace)
          .where('repos.visibility = :public OR repos.id IN (:repo_ids)',
                 public: 'public', repo_ids: current_user.repos.select(:id))
    end
  rescue TeamPolicy::Scope::ScopeError
    Repo.none
  end

  # team_id => the current user's TeamRole, one query for all rows
  def team_roles
    return Hash.new(TeamRole.system(TeamRole::OWNER)) if current_user.team_admin?

    @team_roles ||= current_user.team_members.includes(:team_role).to_h { |m| [ m.team_id, m.team_role ] }
  end
end
