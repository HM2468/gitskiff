# frozen_string_literal: true

module EventBus
  module Recipients
    class CommentCreated < Base
      private

      def collect
        comment = subject
        # Discussions on PRs, tickets and KB documents notify users;
        # commit comments stay webhook / IM only
        return unless comment && (comment.for_pull_request? || comment.for_ticket? || comment.for_wiki_entry?)

        add(mentioned_users(comment), 'mentioned')

        if comment.for_wiki_entry?
          ids = [comment.target.creator_id, comment.parent&.author_id].compact
          add(Mentions::Eligibility.new(comment.target).by_ids(ids), 'author')
          return
        end

        target = comment.target
        if target
          add(target.assignee, 'assignee') if target.respond_to?(:assignee)
          add(target.reviewer_users.to_a, 'reviewer') if target.respond_to?(:reviewer_users)
          add(target.author, 'author') if target.respond_to?(:author)
        end

        add(comment.parent&.author, 'replied') if comment.parent_id.present?
      end

      # The users the comment mentioned when it was created (Comment#notifiable_mention_ids,
      # frozen in the event), still able to read the target: the mail quotes the comment
      def mentioned_users(comment)
        Mentions::Eligibility.new(comment.target).by_ids(event.metadata['mentioned_user_ids'])
      end
    end
  end
end
