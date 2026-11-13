# frozen_string_literal: true

module EventBus
  module Recipients
    # comment.mentions_added: the users an edit of a PR / ticket comment newly
    # @mentioned (frozen in the event by Comment#on_comment_commit), still able
    # to read the target. The editor is the actor and is left out.
    class CommentMentionsAdded < Base
      private

      def collect
        comment = subject
        return unless comment && (comment.for_pull_request? || comment.for_ticket? || comment.for_wiki_entry?)

        add(Mentions::Eligibility.new(comment.target).by_ids(event.metadata['mentioned_user_ids']), 'mentioned')
      end
    end
  end
end
