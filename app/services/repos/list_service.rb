module Repos
  class ListService
    include PunditCan
    include Pageable
    attr_reader :current_user, :namespace, :params

    def initialize(user, namespace, params = {})
      @current_user = user
      @namespace = namespace
      @params = params
    end

    def load_repos(opts = {})
      if namespace.is_a?(Team)
        load_team_repos(namespace)
      else
        Repo.none
      end
    end

    # Returns a filtered, sorted, paginated Kaminari relation.
    # Scope: repos under the team's namespace (limited to what the member can
    # read) when namespace is a Team, else repos under the user's personal
    # namespace. Repos a user created inside a team namespace are excluded.
    def call
      repos = base_scope.joins(:namespace).readonly(false)
                        .includes(namespace: [ :team, :user ])

      repos = filter_by_query(repos)
      repos = filter_by_type(repos)
      repos = filter_by_status(repos)
      repos = filter_by_role(repos)
      repos = sort(repos)
      repos.page(page).per(per_page)
    end

    # Unfiltered, unpaginated repo scope (used for namespace-level overview stats).
    def base_scope
      @base_scope ||= namespace.is_a?(Team) ? load_team_repos(namespace) : personal_repos
    end

    # { repo_id => the viewer's effective RepoMember level } over the base
    # scope — the team list's My role column, filter and option counts (the
    # level is computed per repository, User#repo_access_levels)
    def repo_roles
      @repo_roles ||= current_user.repo_access_levels(base_scope.includes(:team, :namespace))
    end

    private

    def filter_by_query(repos)
      q = params[:q].to_s.strip
      return repos if q.blank?
      repos.where('repos.name ILIKE :q OR repos.path ILIKE :q', q: "%#{Repo.sanitize_sql_like(q)}%")
    end

    def filter_by_type(repos)
      case params[:type].to_s
      when 'public'   then repos.where(visibility: 'public')
      when 'private'  then repos.where(visibility: 'private')
      else repos
      end
    end

    def filter_by_status(repos)
      case params[:status].to_s
      when 'active'   then repos.where(archived: false)
      when 'archived' then repos.archived
      else repos
      end
    end

    # The viewer's role is not a column: keep the repositories holding the
    # requested level (a RepoMember key, e.g. "maintainer")
    def filter_by_role(repos)
      level = RepoMember.access_levels[params[:role].to_s]
      return repos unless level&.positive?

      repos.where(id: repo_roles.select { |_id, held| held == level }.keys)
    end

    def sort(repos)
      case params[:sort].to_s
      when 'name'   then repos.reorder('repos.name asc')
      when 'pushed' then repos.reorder('repos.last_push_at desc nulls last')
      else               repos.recently_updated_first
      end
    end

    def load_namespace_repos(namespace)
      namespace.repos
    end

    def load_team_repos(team)
      TeamPolicy::Scope.new(current_user, team).resolve_repos.where(namespace_id: team.namespace&.id)
    end

    def personal_repos
      current_user.namespace&.repos || Repo.none
    end
  end
end
