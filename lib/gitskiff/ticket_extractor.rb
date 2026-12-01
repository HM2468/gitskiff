# frozen_string_literal: true

module Gitskiff
  class TicketExtractor
    LINK_TICKET = '[Ll]ink(?:ed|ing)?|[Rr]elat(?:e[d]?|ing)'.freeze
    COMMANDS = [
        # commit link ticket
        '[Ll]ink(?:ed|ing)?|[Rr]elat(?:e[d]?|ing)',
        # close ticket
        '[Cc]los(?:e[sd]?|ing)|[Ff]ix(?:ed)?|[Rr]esolved',
        # comment ticket
        '[Cc]omment|[Rr]eply'
    ].join('|').freeze

    # A ticket reference in a commit message: the bare ident ("closes
    # ISSUE-12", with the prose boundaries of Gitskiff::Regex::TICKET_IDENT_REF_*)
    # or the ident closing a ticket URL (…/tickets/ISSUE-12,
    # …/tickets?id=ISSUE-12); the ident shape is Gitskiff::Regex::TICKET_IDENT
    TICKET_URL = '[a-zA-Z]+:\/\/[0-9a-zA-Z_\.\:]+(\/[0-9a-zA-Z_\-\/]+){1,7}(\/tickets)*(\?\S*(id|ticket_id|ticket)\=|\/)'.freeze
    TICKET_IDENT = "(?:#{TICKET_URL}|#{Gitskiff::Regex::TICKET_IDENT_REF_BEFORE})(?<ident>" \
                   "#{Gitskiff::Regex::TICKET_IDENT.source})#{Gitskiff::Regex::TICKET_IDENT_REF_AFTER}".freeze
    TICKET_IDENTS = "(?<idents>((#{TICKET_IDENT})\\s*)+)".freeze
    TICKET_COMMAND_REGEX = "(?<command>#{COMMANDS})".freeze
    TICKET_STATE_TO = '(?<state_to>state(\s+|_|-)to|(状态)?(变|更改|修改|变更|更新)(为)?)'.freeze

    # "Link ISSUE-12,
    # link https://example.com/team/repo/tickets/BUG-3,
    # close https://example.com/team/home/tickets?id=FEAT-4&a=b,
    # close QUEST-5,
    # comment CHORE-6"
    #
    # {
    #   link: ['ISSUE-12', 'BUG-3'],
    #   close: ['FEAT-4', 'QUEST-5'],
    #   comment: ['CHORE-6'],
    #   custom_command_working: [REPO-7],
    #   custom_command_completed: [REPO-8]
    # }
    #
    def tickets_by_message(message, ticket_states)
      result = {}
      return result unless message.present?
      return result unless ticket_states.present?

      # Legacy per-state custom commands were dropped with the dynamic
      # ticket schema (ticket_states has no `command` column any more);
      # state_custom_command_regex degrades to a never-matching branch.
      state_commands = []
      state_titles = ticket_states.map(&:display_title).reject(&:blank?)

      regex = Regexp.new("(#{state_custom_command_regex(state_commands)}|#{TICKET_COMMAND_REGEX})?"\
                         "[\s\S]*"\
                         "#{TICKET_IDENTS}"\
                         "[\s\S]*"\
                         "#{state_title_regex(state_titles)}?")

      # regex group: [<custom_command>, <ident>(custom_command),
      #               <command>, <ident>(command),
      #               <ident>(state_to), <state_to>, <state_title>,
      #               <link>]
      message.to_enum(:scan, regex).map { Regexp.last_match }.each do |match|
        command = if match[:custom_command].present?
          "custom_command_#{match[:custom_command]}"
                  elsif match[:command].present?
          match[:command].downcase.to_sym
                  elsif match[:state_to].present?
          "state_to_#{match[:state_title]}"
                  else
          :link
                  end

        if match[:idents].present?
          result[command] ||= []
          match[:idents].to_enum(:scan, Regexp.new(TICKET_IDENT)).map { Regexp.last_match }.each do |m|
            result[command] << m[:ident] unless m[:ident].blank? || result[command].include?(m[:ident])
          end
        end
      end

      result
    end

    def state_title_regex(state_titles)
      "(#{TICKET_STATE_TO}\\s*(?<state_title>#{state_titles.join('|')}))"
    end

    def state_custom_command_regex(state_commands)
      r = state_commands.present? ? state_commands.join('|') : '$a' # $a mean impossible
      "(?<custom_command>(?i)#{r})"
    end

    def pr_relate_ticket(body)
      regex = Regexp.new(TICKET_IDENT)
      body.scan(regex).flatten.uniq
    end

    def commit_link_ticket_regex
      Regexp.new("#{LINK_TICKET}[\s\S]*#{TICKET_IDENTS}")
    end
  end
end
