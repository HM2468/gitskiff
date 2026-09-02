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

        def target_iid(comment)
          target = comment.target
          target.respond_to?(:iid) ? target.iid : nil
        end

        def target_title(comment)
          comment.target&.try(:title)
        end

        def comment_url(comment)
          repo_pull_request_url(comment.repo, comment.target, anchor: comment.anchor) if comment.repo
        rescue
          nil
        end
      end
    end
  end
end
