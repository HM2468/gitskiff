module ScopeConcerns
  module Repo
    extend ActiveSupport::Concern
    included do
      # The team repos the member reads — the same rule as a single repo
      # check (User#repo_access_level): a role that derives Viewer or more
      # reads every team repo; otherwise the public ones and those the member
      # holds an explicit repo_members grant on
      def resolve_repo_ids
        return team.team_repo_ids if member_role.repo_access_level >= ::RepoMember::READER

        repo_ids = team.team_repo_ids(public: 'public')
        repo_ids += ::RepoMember.where(user_id: user.id, repo_id: team.repos.select(:id)).pluck(:repo_id)
        repo_ids.uniq
      end

      def resolve_repos
        team.repos.where(id: resolve_repo_ids)
      end

      def can_pr_repos
        resolve_repos
      end
    end
  end
end
