module ScopeConcerns
  module Repo
    extend ActiveSupport::Concern
    included do
      def resolve_repo_ids
        return team.repo_ids_with_cache if member_role.global_read_repo?

        repo_ids = team.repo_ids_with_cache(public: 'public')
        return repo_ids unless member_role.read_repo?

        if member_role.global_read_internal_source_repo?
          repo_ids += team.repo_ids_with_cache(public: 'internal')
        end

        repo_ids += user.repos.in_team(team).pluck(:id)
        repo_ids.uniq
      end

      def resolve_repos
        team_repos = team.repos
        return team_repos if member_role.global_read_repo?
        return team_repos.visibility_public unless member_role.read_repo?

        team_repos.where(id: resolve_repo_ids)
      end

      def can_pr_repos
        team_repos = team.repos
        return team_repos if member_role.global_read_repo?
        return team_repos.public_or_internal_only unless member_role.read_repo?
        team_repos.where(id: resolve_repo_ids)
      end
    end
  end
end
