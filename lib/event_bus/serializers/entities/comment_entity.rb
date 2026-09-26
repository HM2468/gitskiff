# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module CommentEntity
        extend self
        include Base

        def build(comment)
          return nil unless comment
          {
            type:         'Comment',
            id:           comment.id,
            body:         comment.body,
            author:       UserEntity.build(comment.author),
            target_type:  comment.target_type,
            target_id:    comment.target_id,
            target_iid:   target_iid(comment),
            target_title: target_title(comment),
            url:          comment_url(comment),
            created_at:   comment.created_at&.iso8601,
            updated_at:   comment.updated_at&.iso8601
          }
        end

        private

        # Commit comments have no loadable target (Commit is not an AR model)
        def target_iid(comment)
          return nil if comment.for_commit?

          comment.target.try(:iid)
        end

        def target_title(comment)
          return nil if comment.for_commit?

          comment.target.try(:title)
        end

        def comment_url(comment)
          if comment.for_ticket? && comment.target
            ticket_url(comment.target, anchor: comment.anchor)
          elsif comment.for_pull_request? && comment.target
            pull_request_url(comment.target, anchor: comment.anchor)
          elsif comment.for_commit? && comment.repo
            repo_commit_url(*repo_params(comment.repo), comment.commit_id, anchor: comment.anchor)
          end
        end
      end
    end
  end
end
