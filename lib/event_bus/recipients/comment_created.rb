# frozen_string_literal: true

module EventBus
  module Recipients
    class CommentCreated < Base
      MENTION_PATTERN = /@([\w.\-]+)/

      private

      def collect
        comment = subject
        # Only discussions on PRs and tickets (including replies there) notify users;
        # commit comments stay webhook / IM only
        return unless comment && (comment.for_pull_request? || comment.for_ticket?)

        add(mentioned_users(comment), 'mentioned')

        target = comment.target
        if target
          add(target.assignee, 'assignee') if target.respond_to?(:assignee)
          add(target.reviewer_users.to_a, 'reviewer') if target.respond_to?(:reviewer_users)
          add(target.author, 'author') if target.respond_to?(:author)
        end

        add(comment.parent&.author, 'replied') if comment.parent_id.present?
      end

      def mentioned_users(comment)
        return [] if comment.body.blank?

        team = comment.repo&.team
        comment.body.scan(MENTION_PATTERN).flatten.uniq.map { |username| User.find_by_username_or_name(username, team) }
      end
    end
  end
end
