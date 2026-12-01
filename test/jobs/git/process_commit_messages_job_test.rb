# frozen_string_literal: true

require 'test_helper'

# Commit messages on push: the "[ISSUE-12] …" prefix links the commit when
# the repository's commit_ticket_link_enabled switch is on; explicit
# commands (Gitskiff::TicketExtractor) run regardless of it.
class Git::ProcessCommitMessagesJobTest < ActiveSupport::TestCase
  Commit = Struct.new(:id, :safe_message) do
    def message = safe_message
  end

  setup do
    @user = IntegrationTests::Fixtures.alice
    @team = IntegrationTests::Fixtures.create_team('itest-commit-link', members: { @user => TeamRole::DEVELOPER })
    @ticket = IntegrationTests::Fixtures.ticket(team: @team, user: @user, title: 'Commit link target')
    # Only the team and the switch are read, so no Git repository is needed
    @repo = Repo.new(id: 0, team: @team)
  end

  test 'a message opening with a bracketed ident links the commit when the switch is on' do
    push("[#{@ticket.ident}] Fix the login redirect")
    assert_equal 1, linked_commits.size
  end

  test 'nothing is linked with the switch off, by a bare mention or by a later bracket' do
    push("[#{@ticket.ident}] Fix the login redirect", enabled: false)
    push("Mentions #{@ticket.ident} in passing")
    push("Login redirect [#{@ticket.ident}]")
    push("[#{@ticket.ident.downcase}] lower-case key")
    assert_empty linked_commits
  end

  test 'an explicit link command links regardless of the switch' do
    push("link #{@ticket.ident}", enabled: false)
    assert_equal 1, linked_commits.size
  end

  test '"fixes" closes the ticket' do
    push("fixes #{@ticket.ident}", enabled: false)
    assert @ticket.reload.phase_resolved?
  end

  test '"state to" moves the ticket to the state named by its display title' do
    target = @ticket.ticket_type.ticket_states.where.not(id: @ticket.state_id).first
    push("#{@ticket.ident} state to #{target.display_title}", enabled: false)
    assert_equal target.id, @ticket.reload.state_id
  end

  test 'state titles are matched literally' do
    state = Struct.new(:display_title)
    result = Gitskiff::TicketExtractor.new.tickets_by_message('ISSUE-1 state to Done (WIP+', [ state.new('Done (WIP+') ])
    assert_equal({ 'state_to_Done (WIP+' => [ 'ISSUE-1' ] }, result)
  end

  private

  def push(message, enabled: true)
    @repo.commit_ticket_link_enabled = enabled
    job = Git::ProcessCommitMessagesJob.new
    job.instance_variable_set(:@repo, @repo)
    job.send(:process_commit_messages_tickets, @user, Commit.new(SecureRandom.hex(20), message))
  end

  def linked_commits
    @ticket.operate_logs.where(state_type: TicketOperateLog::STATE_TYPE[:link_commit]).pluck(:after_change_value)
  end
end
