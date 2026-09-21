# frozen_string_literal: true

module EventBus
  module Recipients
    class CommentCreated < Base
      MENTION_PATTERN = /@([\w.\-]+)/

      def call
        comment = subject
        return [] unless comment

        users = []

        pull_request = comment.target
        if pull_request
          users << pull_request.author if pull_request.respond_to?(:author)
          users += pull_request.reviewer_users.to_a if pull_request.respond_to?(:reviewer_users)
        end

        # Reply-to: parent comment author
        users << comment.parent.author if comment.parent_id.present? && comment.parent

        # @mention users from comment body
        if comment.body.present?
          team = comment.repo&.team
          comment.body.scan(MENTION_PATTERN).flatten.each do |username|
            users << User.find_by_username_or_name(username, team)
          end
        end

        filter(users)
      end
    end
  end
end
