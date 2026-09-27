# frozen_string_literal: true

# Review thread (diff position) on a pull request
class DiffPositionPolicy < ApplicationPolicy
  def initialize(user, diff_position)
    super
    @user = user
    @diff_position = diff_position
  end

  # Resolve / unresolve: anyone who can update the PR, or the thread's author
  def resolve!
    return false if @user.blank? || @diff_position.pull_request.blank?
    return true if @diff_position.author_id == @user.id

    PullRequestPolicy.new(@user, @diff_position.pull_request).update!
  end
end
