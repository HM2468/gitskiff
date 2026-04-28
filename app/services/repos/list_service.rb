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

    private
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
