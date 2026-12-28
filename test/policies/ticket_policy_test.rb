# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# TicketPolicy: a ticket bound to a repository — a personal repository's
# issues, a team ticket linked to one — answers through RepoPolicy (the
# repository access level); a team ticket without a repository through
# TeamPolicy with the ticket's participants as "related to me".
class TicketPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @manager = build_user.tap { |user| join(user, @team, TeamRole::MANAGER) }
    @maintainer = build_user.tap { |user| join(user, @team, TeamRole::MAINTAINER) }
    @developer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    @author = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @collaborator = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @bystander = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @contractor = build_user.tap { |user| join(user, @team, TeamRole::CONTRACTOR) }
  end

  test 'team ticket: participants edit, other members only read' do
    ticket = build_ticket(author: @author, team: @team, participants: [ @collaborator ])

    [ @author, @collaborator ].each do |user|
      assert allowed?(user, ticket, :update), 'participant edits attributes'
      assert allowed?(user, ticket, :update_main), 'participant edits the content'
    end
    assert allowed?(@bystander, ticket, :read)
    assert_not allowed?(@bystander, ticket, :update)
    assert_not allowed?(@bystander, ticket, :update_main)
  end

  test 'team ticket: a global bit edits any ticket' do
    ticket = build_ticket(author: @author, team: @team)

    assert allowed?(@manager, ticket, :update)
    assert allowed?(@manager, ticket, :update_main)
    assert allowed?(@manager, ticket, :destroy)
  end

  test 'team ticket: the author deletes it, a collaborator does not' do
    ticket = build_ticket(author: @author, team: @team, participants: [ @collaborator ])

    assert allowed?(@author, ticket, :destroy)
    assert_not allowed?(@collaborator, ticket, :destroy)
    assert_not allowed?(@bystander, ticket, :destroy)
  end

  test 'team ticket: a contractor reads but never edits, even as a participant' do
    ticket = build_ticket(author: @author, team: @team, participants: [ @contractor ])

    assert allowed?(@contractor, ticket, :read)
    assert_not allowed?(@contractor, ticket, :update)
    assert_not allowed?(@contractor, ticket, :update_main)
    assert_not allowed?(@contractor, ticket, :destroy)
  end

  test 'team ticket: non-members and anonymous visitors get nothing' do
    ticket = build_ticket(author: @author, team: @team)

    %i[read update update_main destroy create_comment].each do |action|
      assert_not allowed?(build_user, ticket, action), "non-member #{action}"
    end
    assert_not allowed?(nil, ticket, :create_comment)
  end

  test 'the ability aliases answer like the actions they map to' do
    ticket = build_ticket(author: @author, team: @team)

    { read_ticket: :read, modify_ticket: :update, modify_ticket_main: :update_main, delete_ticket: :destroy }.each do |ability, action|
      [ @author, @bystander, @manager ].each do |user|
        assert_equal allowed?(user, ticket, action), allowed?(user, ticket, ability), "#{ability} for #{user.username}"
      end
    end
  end

  # Reading a bound ticket follows the repository: whoever reads the
  # repository reads it, a public repository anyone; the team role's ticket
  # read bit adds nothing — the contractor, who reads every unbound ticket,
  # reads no bound ticket of a private repository
  test 'repo ticket: reading follows the repo' do
    private_ticket = build_ticket(author: @author, team: @team, repo: build_repo(team: @team))
    public_ticket = build_ticket(author: @author, team: @team, repo: build_repo(team: @team, visibility: 'public'))

    assert allowed?(@developer, private_ticket, :read), 'Repo Developer'
    assert_not allowed?(@contractor, private_ticket, :read), 'the team ticket read bit alone'
    assert allowed?(@contractor, build_ticket(author: @author, team: @team), :read), 'unbound: the team bit'
    assert_not allowed?(build_user, private_ticket, :read)
    assert allowed?(build_user, public_ticket, :read)
    assert allowed?(@contractor, public_ticket, :read), 'public floor'
  end

  # A team ticket bound to a repository follows the repository access level
  # exactly like a personal issue (RepoConcerns::Issue): the team role's
  # ticket bits and participation decide nothing — Repo Developer edits any
  # bound ticket, a Repo Viewer who is the author or a participant does not,
  # Repo Maintainer deletes any, the author their own
  test 'team ticket bound to a repository: the repository level decides' do
    repo = build_repo(team: @team)
    ticket = build_ticket(author: @author, team: @team, repo:, participants: [ @collaborator ])

    [ @owner, @manager, @maintainer, @developer ].each do |user|
      assert allowed?(user, ticket, :read), "#{user.username} reads"
      assert allowed?(user, ticket, :update), "#{user.username} updates"
      assert allowed?(user, ticket, :update_main), "#{user.username} edits the content"
    end
    [ @author, @collaborator, @bystander, @contractor ].each do |user|
      assert_not allowed?(user, ticket, :update), "#{user.username} updates"
      assert_not allowed?(user, ticket, :update_main), "#{user.username} edits the content"
    end

    [ @owner, @manager, @maintainer ].each do |user|
      assert allowed?(user, ticket, :destroy), "#{user.username} deletes any"
    end
    assert allowed?(@author, ticket, :destroy), 'the author, with read access only'
    assert_not allowed?(@developer, ticket, :destroy), 'Repo Developer, not the author'
    assert_not allowed?(@collaborator, ticket, :destroy), 'a participant'
  end

  # On a public repository the public floor (Repo Viewer) is what the bound
  # ticket gives: anyone reads it, nobody outside the level edits it, and an
  # author who is no team member any more deletes it like an outside author's
  # personal issue
  test 'team ticket bound to a repository: readers of the repository read it, nothing more' do
    outsider = build_user
    public_ticket = build_ticket(author: @author, team: @team, repo: build_repo(team: @team, visibility: 'public'))
    private_ticket = build_ticket(author: @author, team: @team, repo: build_repo(team: @team))

    assert allowed?(outsider, public_ticket, :read), 'public repository'
    assert_not allowed?(outsider, public_ticket, :update)
    assert_not allowed?(outsider, public_ticket, :destroy)
    assert_not allowed?(outsider, private_ticket, :read), 'private repository'
    assert_not allowed?(@contractor, private_ticket, :read), 'the team ticket read bit alone'
    assert_not allowed?(build_user, build_ticket(author: @author, team: @team), :read), 'unbound ticket'

    visitor = build_user
    visitor_ticket = build_ticket(author: visitor, team: @team, repo: build_repo(team: @team, visibility: 'public'))
    assert allowed?(visitor, visitor_ticket, :destroy), 'an outside author on a public repository still reads it'
    assert_not allowed?(visitor, build_ticket(author: visitor, team: @team), :destroy), 'an unbound team ticket is the team\'s'
  end

  # Personal-repository issues (RepoConcerns::Issue): editing needs Repo
  # Developer, deleting Repo Maintainer or authorship; participation grants nothing
  test 'repo issue: write access edits any issue, read access none' do
    [ build_repo(owner: build_user), build_repo(owner: build_user, visibility: 'public') ].each do |repo|
      developer = build_user.tap { |user| grant(user, repo, :developer) }
      author = build_user.tap { |user| grant(user, repo, :reader) }
      collaborator = build_user.tap { |user| grant(user, repo, :reader) }
      issue = build_ticket(author:, repo:, participants: [ collaborator ])

      [ developer, repo.owner ].each do |user|
        assert allowed?(user, issue, :update), "#{user.username} updates, #{repo.visibility}"
        assert allowed?(user, issue, :update_main), "#{user.username} edits the content, #{repo.visibility}"
      end
      [ author, collaborator, build_user ].each do |user|
        assert_not allowed?(user, issue, :update), "#{user.username} updates, #{repo.visibility}"
        assert_not allowed?(user, issue, :update_main), "#{user.username} edits the content, #{repo.visibility}"
      end
    end
  end

  test 'repo issue: repo maintainers and the author delete' do
    [ build_repo(owner: build_user), build_repo(owner: build_user, visibility: 'public') ].each do |repo|
      admin = build_user.tap { |user| grant(user, repo, :admin) }
      maintainer = build_user.tap { |user| grant(user, repo, :maintainer) }
      developer = build_user.tap { |user| grant(user, repo, :developer) }
      author = build_user.tap { |user| grant(user, repo, :reader) }
      collaborator = build_user.tap { |user| grant(user, repo, :reader) }
      issue = build_ticket(author:, repo:, participants: [ collaborator ])

      assert allowed?(admin, issue, :destroy), "admin, #{repo.visibility}"
      assert allowed?(maintainer, issue, :destroy), "maintainer, #{repo.visibility}"
      assert allowed?(repo.owner, issue, :destroy), "owner, #{repo.visibility}"
      assert allowed?(author, issue, :destroy), "author with read access only, #{repo.visibility}"
      assert_not allowed?(developer, issue, :destroy), "Repo Developer, not the author, #{repo.visibility}"
      assert_not allowed?(collaborator, issue, :destroy), "participant, #{repo.visibility}"
      assert_not allowed?(build_user, issue, :destroy), "outsider, #{repo.visibility}"
    end
  end

  test 'repo issue: an author who lost access no longer deletes' do
    former_reader = build_user
    private_issue = build_ticket(author: former_reader, repo: build_repo(owner: build_user))
    visitor = build_user
    visitor_issue = build_ticket(author: visitor, repo: build_repo(owner: build_user, visibility: 'public'))

    assert_not allowed?(former_reader, private_issue, :destroy), 'no access to the private repo any more'
    assert allowed?(visitor, visitor_issue, :destroy), 'an outside author on a public repo still reads it'
  end

  test 'repo issue: creating needs write access, also on public repos' do
    developer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    public_repo = build_repo(team: @team, visibility: 'public')

    assert allowed?(developer, public_repo, :create_ticket)
    assert_not allowed?(@author, public_repo, :create_ticket), 'member: read access only'
    assert_not allowed?(build_user, public_repo, :create_ticket), 'non-member'
    assert_not allowed?(nil, public_repo, :create_ticket)
  end

  test 'repo issue: explicit repo_members grants count' do
    repo = build_repo(owner: build_user)
    issue = build_ticket(author: build_user, repo:)
    reader = build_user.tap { |user| grant(user, repo, :reader) }
    developer = build_user.tap { |user| grant(user, repo, :developer) }
    admin = build_user.tap { |user| grant(user, repo, :admin) }

    assert allowed?(reader, issue, :read)
    assert_not allowed?(reader, issue, :update)
    assert allowed?(developer, issue, :update_main)
    assert_not allowed?(developer, issue, :destroy)
    assert allowed?(build_user.tap { |user| grant(user, repo, :maintainer) }, issue, :destroy)
    assert allowed?(admin, issue, :destroy)
    assert allowed?(repo.owner, issue, :destroy)
  end

  # A member locked by the team holds no repository access (User#repo_access_level
  # answers 0): no ticket bound to a private repository; a public one reads
  # like anyone's, bound ticket included, and the author rule follows it
  test 'team ticket bound to a public repository: a locked member reads it, nothing more' do
    locked = build_user
    join(locked, @team, TeamRole::MANAGER, active: false)
    public_repo = build_repo(team: @team, visibility: 'public')
    ticket = build_ticket(author: locked, team: @team, repo: public_repo)

    assert allowed?(locked, ticket, :read), 'public repo'
    assert_not allowed?(locked, ticket, :update)
    assert allowed?(locked, ticket, :destroy), 'their own ticket, like any author who still reads the repository'
    assert_not allowed?(locked, build_ticket(author: @author, team: @team, repo: public_repo), :destroy), "somebody else's"
    assert_not allowed?(locked, build_ticket(author: locked, team: @team, repo: build_repo(team: @team)), :read), 'private repo'
  end

  # Archiving a repository freezes the tickets bound to it — a team ticket
  # like a personal issue — while a team ticket without a repository is the
  # team's and stays writable
  test 'archiving a repository freezes the tickets bound to it, never an unbound team ticket' do
    archived = build_repo(team: @team, archived: true)
    bound = build_ticket(author: @author, team: @team, repo: archived)
    assert_not allowed?(@manager, bound, :update), 'a team ticket bound to an archived repository'
    assert_not allowed?(@manager, bound, :destroy)
    assert allowed?(@manager, bound, :read), 'it stays readable'

    unbound = build_ticket(author: @author, team: @team)
    assert allowed?(@author, unbound, :update), 'a team ticket without a repository is the team\'s'

    owner = build_user
    issue = build_ticket(author: owner, repo: build_repo(owner:, archived: true))
    assert_not allowed?(owner, issue, :update), 'a personal issue is read-only with its archived repo'
  end

  # Comment deletion on a personal-repository issue goes through
  # RepoPolicy#destroy_comment! (CommentPolicy#repo_comment_target?), not
  # TicketPolicy#destroy!: the comment's author, or Repo Maintainer and above.
  # The issue author rule of destroy_ticket! covers the issue itself only —
  # an author with read access deletes their issue, not somebody else's comment
  # (docs/design/repo_permissions.md "Repository gates"); a team ticket's comments
  # still answer through TicketPolicy, the ticket's author included
  test 'repo issue: comments are deleted by their author or a repo maintainer, not by the issue author alone' do
    repo = build_repo(owner: build_user)
    author = build_user.tap { |user| grant(user, repo, :reader) }
    commenter = build_user.tap { |user| grant(user, repo, :reader) }
    bystander = build_user.tap { |user| grant(user, repo, :reader) }
    maintainer = build_user.tap { |user| grant(user, repo, :maintainer) }
    admin = build_user.tap { |user| grant(user, repo, :admin) }
    issue = build_ticket(author:, repo:)
    comment = Comment.new(id: next_policy_id, target: issue, author: commenter)

    assert allowed?(commenter, comment, :destroy), 'comment author'
    assert allowed?(author, issue, :destroy), 'the issue author deletes the issue'
    assert_not allowed?(author, comment, :destroy), 'issue author with Repo Viewer'
    assert allowed?(maintainer, comment, :destroy), 'Repo Maintainer'
    assert allowed?(admin, comment, :destroy), 'repo admin'
    assert_not allowed?(bystander, comment, :destroy)
  end
end
