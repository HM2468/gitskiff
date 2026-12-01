# encoding: utf-8

module Teams
  class MemberService < Service::Base
    class << self
      def move_user_outside_team(user, current_user, team)
        admin_user =  team.admin_user
        return false if user == team.owner
        begin
          ActiveRecord::Base.transaction do
            user.namespace.namespace_repos.where(team_id: team.id).each do |repo|
              Repos::DestroyService.new(repo, current_user).call
            end

            user.own_repos.where(team_id: team.id).each do |repo|
              repo.update!(creator_id: admin_user.id)
            end
            revoke_team_repo_grants(user, team)
            team_member = team.member(user)
            team_member.update_by = current_user
            team_member.try(:destroy)
          end
        rescue => ex
          Gitskiff::AppLogger.info "Teams::MemberService::move_user_outside_team #{ex.message}\n#{ex.backtrace.join("\n")}"
          return false
        end
        true
      end

      def remove_user_to_team_resources(_team, _current_user, _invite_params)
      end

      # A member leaving the team keeps no access to its repos: their
      # repo_members grants go, and an Owner record passes to the team owner
      # first, so no repo is left without an owner.
      def revoke_team_repo_grants(user, team)
        RepoMember.where(user_id: user.id, repo_id: team.repos.select(:id)).find_each do |grant|
          if grant.level_owner?
            owner_grant = RepoMember.find_or_initialize_by(repo_id: grant.repo_id, user_id: team.owner_id)
            owner_grant.update!(access_level: RepoMember::OWNER, invited_by_id: grant.invited_by_id)
          end
          grant.destroy!
        end
      end

      def send_notification(from, to, team, target, transfer_type)
        team_path = ActionController::Base.helpers.link_to(team.name, "/#{team.path}")
        if target.is_a?(Repo)
          repo_path = ActionController::Base.helpers.link_to(target.path_with_namespace, "/#{team.path}/#{target.path}")
          content = ('Your repository %{repo_path} has been transferred to the team %{team_path}' % { repo_path:, team_path: })
        else
          nil
        end
      end

      protected
    end
  end
end
