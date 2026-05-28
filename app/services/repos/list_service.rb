module Repos
  class ListService
    include PunditCan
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

    # Returns a filtered, sorted, paginated Kaminari relation for the current user's repos.
    def execute
      repos = current_user.repos
                          .joins(:namespace).readonly(false)
                          .includes(namespace: [ :team ], lang: [])

      repos = filter_by_query(repos)
      repos = filter_by_type(repos)
      repos = sort(repos)
      repos.page(params[:page] || 1).per(20)
    end

    private

    def filter_by_query(repos)
      q = params[:q].to_s.strip
      return repos if q.blank?
      repos.where('repos.name ILIKE :q OR repos.path ILIKE :q', q: "%#{q}%")
    end

    def filter_by_type(repos)
      case params[:type].to_s
      when 'public'   then repos.where(visibility: 'public')
      when 'private'  then repos.where(visibility: 'private')
      when 'internal' then repos.where(visibility: 'internal')
      else repos
      end
    end

    def sort(repos)
      case params[:sort].to_s
      when 'name'  then repos.reorder('repos.name asc')
      when 'stars' then repos.reorder('repos.stars_count desc nulls last')
      else              repos.reorder('repos.updated_at desc nulls last')
      end
    end

    def load_namespace_repos(namespace)
      namespace.repos
    end

    def load_team_repos(team)
      if can?(current_user, :access, team)
        TeamPolicy::Scope.new(current_user, team).resolve_repos
      else
        team.visible_repos(current_user)
      end
    end
  end
end
