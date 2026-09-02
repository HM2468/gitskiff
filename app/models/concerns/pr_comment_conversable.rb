module PrCommentConversable
  extend ActiveSupport::Concern
  include PrConversationCreatable

  included do
    after_create :handle_pr_conversations_on_create
    after_commit :touch_pr_conversation_on_update, on: :update
    after_commit :cleanup_pr_conversations_on_destroy, on: :destroy
  end

  def pr_conversation
    if for_pr_normal_comment?
      comment_conversation
    elsif for_pr_review?
      pr_review_conversation
    else
      dp_conversation
    end
  end

  def pr_conversation_anchor
    if for_pr_normal_comment?
      [ 'Comment', root_comment_id ]
    elsif for_pr_review?
      [ 'PrReview', pr_review&.id ]
    else
      [ 'DiffPosition', diff_position_id ]
    end
  end

  def touch_conversation
    if for_pr_normal_comment?
      comment_conversation&.reset_update_time
    elsif for_pr_review?
      pr_review_conversation&.reset_update_time
    elsif diff_position_id.present?
      dp_conversation&.reset_update_time
    end
  end

  def comment_conversation
    PrConversation.find_by(resource_object_type: 'Comment', resource_object_id: root_comment_id)
  end

  def dp_conversation
    PrConversation.find_by(resource_object_type: 'DiffPosition', resource_object_id: diff_position_id)
  end

  def pr_review_conversation
    review_id = pr_review&.id
    review_id ? PrConversation.find_by(resource_object_type: 'PrReview', resource_object_id: review_id) : nil
  end

  private

  def pr_conversation_attrs
    {
      pull_request_id: target_id,
      resource_object_id: id,
      resource_object_type: 'Comment',
      public_state: 1,
      created_at:,
      updated_at:
    }
  end

  def handle_pr_conversations_on_create
    handle_normal_comment_conversation
    handle_dp_comment_conversation
  end

  def touch_pr_conversation_on_update
    touch_conversation
  end

  def cleanup_pr_conversations_on_destroy
    revoke_diff_position
    revoke_dp_conversation
    revoke_comment_conversation
    touch_parent_conversation_on_destroy
  end

  def handle_normal_comment_conversation
    return unless for_pr_normal_comment?

    if root?
      create_pr_conversation
    else
      comment_conversation&.reset_update_time
    end
  end

  def handle_dp_comment_conversation
    return if diff_position_id.blank?

    if for_pr_review?
      pr_review_conversation&.reset_update_time
    else
      dp_conv = dp_conversation
      if dp_conv.present?
        dp_conv.reset_update_time
      else
        ensure_dp_conversation
      end
    end
  end

  def ensure_dp_conversation
    if diff_position.nil?
      errors.add(:base, 'The target object of the reply may have been removed')
      raise ActiveRecord::Rollback
    else
      first_root_id = diff_position.comments.where(parent_id: nil, pr_review_id: nil).first&.id
      diff_position.create_pr_conversation if first_root_id.present? && id == first_root_id
    end
  end

  def touch_parent_conversation_on_destroy
    return if root? && diff_position_id.nil?

    touch_conversation
  end

  def has_normal_comments_in_dp?
    Comment.where(diff_position_id:, pr_review_id: nil).exists?
  end

  def revoke_diff_position
    DiffPosition.find_by(id: diff_position_id)&.destroy unless Comment.where(diff_position_id:).exists?
  end

  def revoke_dp_conversation
    return if diff_position_id.blank? || !root? || for_pr_review? || has_normal_comments_in_dp?

    PrConversation.find_by(resource_object_type: 'DiffPosition', resource_object_id: diff_position_id)&.destroy
  end

  def revoke_comment_conversation
    return if for_pr_review? || !root?

    PrConversation.find_by(resource_object_type: 'Comment', resource_object_id: id)&.destroy
  end
end
