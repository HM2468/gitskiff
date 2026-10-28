# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# CommentPolicy: comments are read like their target, edited by their
# author; pull request comments are deleted only by their author, ticket
# comments also by whoever may delete the ticket.
class CommentPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @manager = build_user.tap { |user| join(user, @team, TeamRole::MANAGER) }
    @ticket_author = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @commenter = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @bystander = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @repo = build_repo(team: @team)
  end

  def comment_on(target, author: @commenter)
    Comment.new(id: next_policy_id, target:, author:)
  end

  test 'only the author edits a comment' do
    comment = comment_on(build_ticket(author: @ticket_author, team: @team))

    assert allowed?(@commenter, comment, :update)
    assert_not allowed?(@ticket_author, comment, :update)
    assert_not allowed?(@manager, comment, :update)
  end

  test 'a pull request comment is deleted only by its author' do
    comment = comment_on(build_pull_request(repo: @repo, author: @ticket_author))

    assert allowed?(@commenter, comment, :destroy)
    assert_not allowed?(@owner, comment, :destroy), 'not even the repo owner'
    assert_not allowed?(@ticket_author, comment, :destroy), 'not the pull request author'
  end

  test 'a team ticket comment is deleted by its author, the ticket author or a global deleter' do
    comment = comment_on(build_ticket(author: @ticket_author, team: @team, participants: [ @commenter ]))

    assert allowed?(@commenter, comment, :destroy), 'comment author'
    assert allowed?(@ticket_author, comment, :destroy), 'ticket author'
    assert allowed?(@manager, comment, :destroy), 'global ticket destroy bit'
    assert_not allowed?(@bystander, comment, :destroy)
  end

  test 'reading a comment follows its target' do
    comment = comment_on(build_pull_request(repo: @repo, author: @ticket_author))
    orphan = Comment.new(id: next_policy_id, author: @commenter)

    assert allowed?(@bystander, comment, :read)
    assert_not allowed?(build_user, comment, :read)
    assert_not allowed?(@commenter, orphan, :read), 'no target'
    assert_not allowed?(@commenter, orphan, :update)
    assert_not allowed?(@commenter, orphan, :destroy)
  end
end
