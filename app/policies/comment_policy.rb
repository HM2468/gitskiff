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

  # Deleting: the comment's author, everywhere. On a pull request, or on an
  # issue of a personal repository, Repo Maintainer and above may delete
  # somebody else's comment too; other targets (team tickets, knowledge base
  # documents) answer through their own policy.
  def destroy!
    return false if target.blank?

    return comment_owner? || RepoPolicy.new(@user, target.repo).destroy_comment! if repo_comment_target?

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

  def repo_comment_target?
    target.is_a?(PullRequest) ||
      (target.is_a?(Ticket) && !target.team_scoped? && target.repo.present?)
  end
end
