# frozen_string_literal: true

class Git::ProcessCommitMessagesJob < ApplicationJob
  queue_as :post_receive

  # Command words of Gitskiff::Regex::COMMIT_*_COMMAND, as TicketExtractor
  # keys them (downcased)
  CLOSE_COMMANDS = %i[close closes closed closing fix fixes fixed fixing resolve resolves resolved resolving].freeze
  LINK_COMMANDS  = %i[link linked linking relate related relating].freeze
  sidekiq_options retry: 2

  attr_reader :repo, :oldrev, :newrev, :ref
  delegate :repository, to: :repo

  def perform(repo_id, oldrev, newrev, ref = nil, commit_ids = nil)
    return unless @repo = Repo.find_by(id: repo_id)
    @oldrev, @newrev, @ref, @commit_ids = oldrev, newrev, ref, commit_ids
    commits = pushed_commits
    users = User.where_group_email(commits.map { |commit| commit.author_email.downcase }.uniq)
    commits.each do |commit|
      next if commit.merge_commit?
      user = users.find_user(commit.author_email.downcase)
      next unless user
      user.with_lock do
        key = { user_id: user.id, team_id: repo.team_scoped? ? repo.team_id : 0, commit_sha: commit.id }
        next if CommitMessageReceipt.exists?(key)
        Activities::Context.set(origin: 'system') { process_commit_messages(user, commit) }
        CommitMessageReceipt.create!(key)
      end
    end
  end

  private

  def pushed_commits
    return GitalyClient::CommitService.new(repository.raw_repository).list_commits_by_oid(@commit_ids) if @commit_ids
    @oldrev = new_branch_and_not_first_push? ? 'HEAD' : oldrev
    if GitObject.blank_ref?(oldrev)
      repository.raw_repository.log(ref: newrev, limit: 10000)
    elsif GitObject.blank_ref?(newrev)
      []
    else
      repository.commits_between(oldrev, newrev)
    end
  end

  def new_branch_and_not_first_push?
    branch_count = repository.raw_repository.branch_names.length
    GitObject.blank_ref?(oldrev) && branch_count > 1
  end

  def process_commit_messages(user, commit)
    process_commit_messages_tickets(user, commit)
    process_commit_messages_pull_request(user, commit) if has_opened_pull_request?
  end

  def process_commit_messages_tickets(user, commit)
    link_prefixed_ticket(user, commit) if repo.team_scoped? && repo.commit_ticket_link_enabled?
    modified_msg = commit.safe_message

    ticket_states ||= repo.team_scoped? ? repo.team.ticket_states : TicketState.default_states
    tickets_obj = Gitskiff::TicketExtractor.new.tickets_by_message(modified_msg, ticket_states)
    close_tickets = []
    tickets_obj.each do |key, value|
      repo_tickets.where_idents(value).each do |ticket|
        case key
        when *CLOSE_COMMANDS
          close_tickets << ticket
        when :comment, :reply
          ticket.comment_by_commit(user, commit.id, commit.message, repo.id)
        when *LINK_COMMANDS
          ticket.link_to_commit(user, commit.id, repo.id)
        when /^state_to_/
          # TicketExtractor matched the display title (a system state's title
          # is its translation)
          state_title = key.sub('state_to_', '')
          ticket_state = ticket_states.find { |state| state.display_title == state_title }
          ticket.update(state_id: ticket_state.id, updated_by_id: user.id) if ticket_state
        end
      end
    end
    close_tickets.uniq.each { |ticket| ticket.close_by_commit(user, commit.id, commit.message, repo.id) }
  end

  # "[ISSUE-12] Fix the login redirect": the commit is linked to the ticket
  # its message opens with, when that ident names one of the repository team's
  # tickets. Anything else in the message links nothing.
  def link_prefixed_ticket(user, commit)
    ident = commit.safe_message.to_s[Gitskiff::Regex::COMMIT_TICKET_PREFIX, 'ident']
    return unless ident

    ticket = repo.team.tickets.find_by_team_ident(repo.team, ident)
    ticket&.link_to_commit(user, commit.id, repo.id)
  end

  # The tickets a commit of this repository may name: its team's, or a
  # personal repository's issues
  def repo_tickets
    repo.team_scoped? ? repo.team.tickets : repo.issues
  end

  def process_commit_messages_pull_request(user, commit)
    pull_request_obj = Gitskiff::PullRequestExtractor.comment_pull_request_by_message(commit.safe_message)
    pull_request_obj.each do |key, value|
      pull_requests = repo.pull_requests.where(iid: value)
      pull_requests.each do |pull_request|
        case key
        when :re, :comment, :reply
          pull_request.comment_by_commit(user, commit.id, commit.message)
        end
      end
    end
  end

  def has_opened_pull_request?
    return @has_opened_pull_request unless @has_opened_pull_request.nil?
    @has_opened_pull_request = repo.pull_requests.opened.count > 0
  end
end
