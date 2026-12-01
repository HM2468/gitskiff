# frozen_string_literal: true

module Tickets
  # Links a team repository's commits to the ticket their message opens with
  # ("[ISSUE-12] Fix the login redirect", Gitskiff::Regex::COMMIT_TICKET_PREFIX)
  # while its Link Tickets from Commit Messages switch is on. The commit's
  # author credits the link; a commit whose author email names no user is
  # skipped. Linking is idempotent (Ticket#link_to_commit), so a push and a
  # backfill may see the same commit.
  class CommitPrefixLinker
    BACKFILL_LIMIT = 10_000

    def initialize(repo)
      @repo = repo
    end

    def enabled?
      @repo.team_scoped? && @repo.commit_ticket_link_enabled?
    end

    def link(user, commit)
      return unless enabled?

      ident = commit.safe_message.to_s[Gitskiff::Regex::COMMIT_TICKET_PREFIX, 'ident']
      return unless ident

      ticket = @repo.team.tickets.find_by_team_ident(@repo.team, ident)
      ticket&.link_to_commit(user, commit.id, @repo.id)
    end

    # The commits already pushed when the switch was turned on: the latest
    # BACKFILL_LIMIT reachable from any ref. Returns the number of links made.
    def backfill(limit: BACKFILL_LIMIT)
      return 0 unless enabled? && @repo.repository.exists?

      commits = @repo.repository.raw_repository.log(ref: @repo.default_branch, all: true, limit:)
      users = User.where_group_email(commits.map { |commit| commit.author_email.to_s.downcase }.uniq)
      commits.count do |commit|
        user = users.respond_to?(:find_user) && users.find_user(commit.author_email.to_s.downcase)
        user && link(user, commit)&.previously_new_record?
      end
    end
  end
end
