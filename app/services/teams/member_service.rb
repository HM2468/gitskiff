# encoding: utf-8

module Teams
  class MemberService < Service::Base
    class << self
      def move_user_outside_team(user, current_user, team)
        admin_user =  team.admin_user
        return false if user == team.owner
        begin
          ActiveRecord::Base.transaction do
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

      # A member leaving the team keeps no access to its repos: every
      # repo_members grant goes, Owner records included — a team repository's
      # Owner is the team owner role, so nothing has to be handed over
      def revoke_team_repo_grants(user, team)
        RepoMember.where(user_id: user.id, repo_id: team.repos.select(:id)).find_each(&:destroy!)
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
