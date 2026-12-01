# frozen_string_literal: true

module Comments
  class CreateService < Service::RepoBase
    def call
      params[:comment][:author] = current_user
      reply_id = params[:comment].delete(:reply_id).to_i

      comment = Comment.new(params[:comment])
      comment.repo = repo if repo.present?

      # Defense in depth: a repository's comment targets one of its own
      # pull requests or issues
      if repo.present? && comment.target.respond_to?(:repo_id) && comment.target.repo_id != repo.id
        comment.errors.add(:base, 'Comment target does not belong to this repository')
        return comment
      end

      if reply_id > 0
        root = Comment.find_by(id: reply_id)
        unless root
          comment.errors.add(:base, 'This comment has been deleted!')
          return comment
        end

        # Only 1 level of replies is supported: whatever the user replied to,
        # the new comment is flattened onto that comment's root.
        comment.parent_id = root.root_comment_id
        comment.root_id   = root.root_comment_id
        comment.level     = 1
      end

      if !comment.for_pr_review? && comment.body.blank?
        comment.errors.add(:base, 'Comment content is empty')
        return comment
      end

      comment.save
      comment
    end
  end
end
