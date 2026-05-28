module RepoConcerns
  module PullRequest
    extend ActiveSupport::Concern
    included do
      def read_pull_request!
        return true if @repo.visibility_public?
        return true if pro_contest?

        read_access = -> {
          return true if repo_reporter? || is_owner!
          return false unless repo_reporter?

          block_given? ? yield : false
        }
        if group.present?
          Pundit.policy(@user, group).read_pull_request!(@repo.visibility) { read_access.call }
        elsif @team.present?
          Pundit.policy(@user, @team).read_pull_request!(@repo.visibility) { read_access.call }
        else
          read_access.call
        end
      end

      def update_pull_request!
        update_access = -> {
          return true if repo_master? || is_owner!

          block_given? ? yield : false
        }
        return true if @repo.visibility_public? && update_access.call

        if group.present?
          Pundit.policy(@user, group).update_pull_request!(@repo.visibility) { update_access.call }
        elsif @team.present?
          Pundit.policy(@user, @team).modify_pull_request!(@repo.visibility) { update_access.call }
        else
          update_access.call
        end
      end
      alias :modify_pull_request! :update_pull_request!


      def create_pull_request!(can_create = repo_developer?)
        return false if @user.blank?
        return true if repo.visibility_public?
        return true if pro_contest?

        create_access = -> {
          return true if @repo.visibility_public? && @user.is_a?(User)
          return true if is_owner? || can_create

          block_given? ? yield : false
        }
        if group.present?
          Pundit.policy(@user, group).create_pull_request!(@repo.visibility) { create_access.call }
        elsif @team.present?
          Pundit.policy(@user, @team).create_pull_request!(@repo.visibility) { create_access.call }
        else
          create_access.call
        end
      end
      alias :write_pull_request! :create_pull_request!

      def merge_pull_request!
        merge_access = -> {
          return true if repo_developer?
          return false unless repo_reporter?

          block_given? ? yield : false
        }
        return true if @repo.visibility_public? && merge_access.call

        if group.present?
          Pundit.policy(@user, group).merge_pull_request!(@repo.visibility) { merge_access.call }
        elsif @team.present?
          Pundit.policy(@user, @team).merge_pull_request! { merge_access.call }
        else
          merge_access.call
        end
      end
      alias :accept_pr! :merge_pull_request!

      def close_pull_request!
        access = -> {
          return true if repo_master? || repo_admin?

          block_given? ? yield : false
        }
        return true if @repo.visibility_public? && access.call

        if group.present?
          Pundit.policy(@user, group).close_pull_request!(@repo.visibility) { access.call }
        elsif @team.present?
          Pundit.policy(@user, @team).close_pull_request!(@repo.visibility) { access.call }
        else
          access.call
        end
      end
    end
  end
end
