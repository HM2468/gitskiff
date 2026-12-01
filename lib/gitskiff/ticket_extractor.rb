# frozen_string_literal: true

module Gitskiff
  # Ticket commands in commit messages; the pattern pieces are
  # Gitskiff::Regex::COMMIT_*. Only explicit commands count: a bare ident
  # in the message links nothing (linking by mention is the repository's
  # "[ISSUE-12] …" prefix switch, Git::ProcessCommitMessagesJob).
  class TicketExtractor
    # "Link ISSUE-12,
    # link https://example.com/team/repo/tickets/BUG-3,
    # close https://example.com/team/home/tickets?id=FEAT-4&a=b,
    # close QUEST-5,
    # comment CHORE-6"
    #
    # {
    #   link: ['ISSUE-12', 'BUG-3'],
    #   close: ['FEAT-4', 'QUEST-5'],
    #   comment: ['CHORE-6']
    # }
    #
    def tickets_by_message(message, ticket_states)
      result = {}
      return result unless message.present?
      return result unless ticket_states.present?

      state_titles = ticket_states.map(&:display_title).reject(&:blank?)
      gap = Regex::COMMIT_COMMAND_GAP
      regex = Regexp.new("#{Regex::COMMIT_TICKET_COMMAND}?#{gap}#{Regex::COMMIT_TICKET_REFS}#{gap}#{state_title_regex(state_titles)}?")

      message.to_enum(:scan, regex).map { Regexp.last_match }.each do |match|
        command = if match[:command].present?
          match[:command].downcase.to_sym
                  elsif match[:state_to].present?
          "state_to_#{match[:state_title]}"
                  end
        next unless command

        if match[:idents].present?
          result[command] ||= []
          match[:idents].to_enum(:scan, Regex::COMMIT_TICKET_REFERENCE).map { Regexp.last_match }.each do |m|
            result[command] << m[:ident] unless m[:ident].blank? || result[command].include?(m[:ident])
          end
        end
      end

      result
    end

    # Titles are the team's own state names: escaped, so "(WIP)" or "a+b"
    # match literally and never break or slow the pattern
    def state_title_regex(state_titles)
      "(#{Regex::COMMIT_STATE_TO}\\s*(?<state_title>#{state_titles.map { |title| Regexp.escape(title) }.join('|')}))"
    end

    def pr_relate_ticket(body)
      body.scan(Regex::COMMIT_TICKET_REFERENCE).flatten.uniq
    end
  end
end
