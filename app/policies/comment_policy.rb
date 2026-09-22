class CommentPolicy < ApplicationPolicy
  attr_reader :user, :comment

  def initialize(user, comment)
    super
    @user = user
    @comment = comment
  end

  def read!
    target ? Pundit.policy(@user, target).read! : false
  end
  alias :read_comment! :read!

  def update!
    return false if target.blank?
    comment_owner?
  end
  alias :modify_comment_main! :update!

  def destroy!
    return false if target.blank?

    # PR comments: only the comment author may delete their own comment
    # (maintainers/reviewers must not delete others' comments).
    return comment_owner? if target.is_a?(PullRequest)

    Pundit.policy(@user, target).destroy! do
      comment_owner?
    end
  end
  alias :delete_comment! :destroy!

  private

  def comment_owner?
    @comment.author == @user
  end

  def target
    comment&.target
  end
end
