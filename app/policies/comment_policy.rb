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

    action = target.class.to_s == 'PullRequest' ? :update! : :destroy!

    Pundit.policy(@user, target).send(action) do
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
