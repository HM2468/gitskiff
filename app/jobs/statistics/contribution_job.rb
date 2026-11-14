# frozen_string_literal: true

class Statistics::ContributionJob < ApplicationJob
  queue_as :contribution_statistic
  sidekiq_options retry: 2

  attr_reader :repo, :oldrev, :newrev, :ref

  delegate :repository, to: :repo

  V2_RELEASE_TIME = Time.utc(2020, 1, 1).to_datetime

  def perform(repo_id, oldrev, newrev, ref = nil, commit_ids = nil)
    return unless @repo = Repo.find_by(id: repo_id)

    @oldrev, @newrev, @ref = oldrev, newrev, ref
    @commit_ids = commit_ids

    return if email_date_commits.blank?

    contribution_statistic!
  end

  private

  def email_user
    @email_user ||= User.where_group_email(email_date_commits.keys.uniq)
  end

  def contribution_statistic!
    email_date_commits.each do |email, date_commits|
      ::Gitskiff::AppLogger.info "#{self.class.name}##{__method__} email_date_commits-step one: #{email} | #{date_commits}"
      next date_commits.clear unless user = email_user.find_user(email)

      date_commits.each do |date, commits|
        c = Contribution.find_or_initialize_by(user_id: user.id, date_time: date)
        contribution_row = c.contribution&.dup || ''.b
        ::Gitskiff::AppLogger.info "#{self.class.name}##{__method__}  date_commits-step two: #{user} | #{commits} | #{contribution_row}"
        commit_count, contribution_row = handle_commits!(user, commits, contribution_row)
        ::Gitskiff::AppLogger.info "#{self.class.name}##{__method__}  date_commits-step three: #{commit_count} | #{contribution_row}"
        update_contribution_statistic(date, c, contribution_row) if commit_count > 0
      end
    end
  end

  def email_date_commits
    @email_date_commits ||= no_statistics_commits.each_with_object({}) do |commit, email_date_commits|
      email = commit.author_email.downcase
      date = commit.authored_date.to_datetime.strftime('%Y%m%d')

      email_date_commits[email] ||= {}
      email_date_commits[email][date] ||= []
      email_date_commits[email][date] << commit
    end
  end

  def no_statistics_commits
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

  def handle_commits!(user, commits, contribution_row)
    commit_count = 0
    init_eid_str = ":eid:#{repo.team_id}&"

    commits.each do |commit|
      next if commit.merge_commit?
      next if contribution_row.include?(commit.id) && commit.authored_date < V2_RELEASE_TIME

      match_commit = contribution_row.match(Gitskiff::Regex.contribution_statistic_team_regx(commit.id))
      if !match_commit
        contribution_row << ",pid:#{repo.id}:#{status}:action:#{Event::PUSHED}:commit:#{commit.id}:ref:#{ref}"
        contribution_row << init_eid_str if repo.team_scoped?
      else
        next unless repo.team_scoped?

        team_ids = match_commit[:eid]&.split('&') || []
        next if team_ids.include?(repo.team_id.to_s)

        add_str = team_ids.blank? ? init_eid_str : "#{repo.team_id}&"
        replace_str = match_commit.to_s + add_str
        contribution_row.sub!(match_commit.to_s, replace_str)
      end

      process_commit_messages(user, commit)
      commit_count += 1
    end

    [ commit_count, contribution_row ]
  end

  def update_contribution_statistic(date, c, contribution_row)
    begin
      c.update(contribution: contribution_row)
      c.update_attribute(:created_at, Time.parse(date)) if c.created_at > Time.parse(date) + 1.day
    rescue => ex
      info = { repo: repo.path_with_namespace, message: ex.message }
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info}"
    end
  end

  def process_commit_messages(user, commit)
    process_commit_messages_tickets(user, commit)
    process_commit_messages_pull_request(user, commit) if has_opened_pull_request?
  end

  def process_commit_messages_tickets(user, commit)
    modified_msg = commit.safe_message

    ticket_states ||= repo.team_scoped? ? repo.team.ticket_states : TicketState.default_states
    tickets_obj = Gitskiff::TicketExtractor.new.tickets_by_message(modified_msg, ticket_states)
    close_tickets = []
    tickets_obj.each do |key, value|
      if repo.team_scoped?
        team = repo.team
        tickets = team.tickets.where(ident: value)
      else
        tickets = repo.issues.where(ident: value)
      end

      tickets.each do |ticket|
        case key
        when :close, :closes, :closing, :closed, :fixed, :fix, :resolved
          close_tickets << ticket
        when :comment, :reply
          ticket.comment_by_commit(user, commit.id, commit.message, repo.id)
        when :link, :linked, :linking, :relate, :related, :relating
          ticket.link_to_commit(user, commit.id, repo.id)
        when /^state_to_/
          state_title = key.sub('state_to_', '')
          ticket_state = ticket_states.find { |state| state.title == state_title }
          ticket.update(state_id: ticket_state.id, updated_by_id: user.id)
        when /^custom_command_/
          state_command = key.sub('custom_command_', '')
          ticket_state = ticket_states.find { |state| state.command == state_command }
          ticket.update(state_id: ticket_state.id, updated_by_id: user.id)
        end
      end
    end
    close_tickets.uniq.each { |ticket| ticket.close_by_commit(user, commit.id, commit.message, repo.id) }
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

  def status
    @status ||= repo.visibility
  end
end
