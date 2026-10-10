# frozen_string_literal: true

module Discussions
  # Flat comment thread (no replies) of a ticket or KB doc.
  #
  #   svc = Discussions::CommentService.new(ticket, current_user, params)
  #   svc.list / svc.create / svc.update(comment_id) / svc.destroy(comment_id)
  class CommentService < BaseService
    def list
      return forbidden unless permissions.readable?

      success(payload: cursor_page(subject.comments.where(parent_id: nil).includes(:author)))
    end

    def find(comment_id)
      return forbidden unless permissions.readable?

      comment = find_comment(comment_id)
      comment ? success(payload: { comment: }) : not_found
    end

    def create
      return forbidden unless permissions.commentable?

      comment = Comment.new(target: subject, author: current_user, body: body_param)
      comment.repo = subject.repo if subject.is_a?(Ticket) && subject.in_repo?
      save(comment)
    end

    def update(comment_id)
      comment = find_comment(comment_id)
      return not_found unless comment
      return forbidden unless permissions.comment_editable?(comment)

      comment.assign_attributes(body: body_param, updated_by: current_user)
      save(comment)
    end

    def destroy(comment_id)
      comment = find_comment(comment_id)
      return not_found unless comment
      return forbidden unless permissions.comment_deletable?(comment)

      comment.destroy!
      success(payload: { comment: })
    end

    private

    def find_comment(comment_id)
      subject.comments.includes(:author).find_by(id: comment_id)
    end

    def body_param
      params[:body].to_s.strip
    end

    def save(comment)
      return error(I18n.t('discussions.comments.blank')) if comment.body.blank?
      return success(payload: { comment: }) if comment.save

      error(comment.errors.full_messages.to_sentence)
    end
  end
end
