# frozen_string_literal: true

module Markdown
  # Turns references in prose into links:
  #
  #   @username / @name   a user (team members also by remark or name)
  #   ISSUE-12            a ticket by ident, in the team (viewer must be a member)
  #   #12                 a personal repository's issue by number
  #   !3                  a pull request of the repo, by iid
  #   commit:1a2b3c4      a commit of the repo
  #
  # Unknown targets stay plain text. Lookups are memoized per render.
  class References
    TICKET_IDENT = Gitskiff::Regex::TICKET_IDENT
    PATTERN = /
      (?<![\p{Word}@.\/#!&:])                       # not glued to a word, path or entity
      (?:
        @(?<user>\p{Word}(?:[\p{Word}.\-]*\p{Word})?)
        |\#(?<ticket>\d+)
        |#{Gitskiff::Regex::TICKET_IDENT_REF_BEFORE}(?<ticket>#{TICKET_IDENT})#{Gitskiff::Regex::TICKET_IDENT_REF_AFTER}
        |!(?<pull>\d+)
        |commit:(?<commit>\h{7,40})
      )
      (?![\p{Word}])
    /x

    def self.call(doc, context)
      new(doc, context).call
    end

    def initialize(doc, context)
      @doc = doc
      @context = context
      @memo = Hash.new { |hash, key| hash[key] = lookup(*key) }
    end

    def call
      TextNodes.each(@doc) do |node|
        TextNodes.replace(node, PATTERN) do |match|
          kind = %i[user ticket pull commit].find { |name| match[name] }
          target = @memo[[ kind, match[kind] ]]
          link(kind, match[kind], target) if target
        end
      end
    end

    private

    def lookup(kind, id)
      case kind
      when :user   then User.find_by_username_or_name(id, team)
      when :ticket then ticket(id)
      when :pull   then repo&.pull_request_with_iid(id)
      when :commit then (repo.repository.commit(id) if repo&.valid_repo?)
      end
    rescue StandardError => e
      Rails.logger.warn("[markdown] #{kind} reference #{id}: #{e.class}: #{e.message}")
      nil
    end

    def ticket(id)
      if team
        team.tickets.find_by_ident(id) if team.member(current_user)
      elsif repo
        Ticket.find_by_ident_or_iid_or_id(repo.id, id)
      end
    end

    def link(kind, id, target)
      text, href, title = case kind
                          when :user
                            name = @context[:keep_username] ? id : target.nickname(current_user, team)
                            [ "@#{name}", routes.user_profile_path(target.username), nil ]
                          when :ticket
                            # a bare ident stays bare; a number keeps its "#"
                            [ id.match?(/\A\d+\z/) ? "##{id}" : id, TicketsHelper.ticket_path(target), target.title ]
                          when :pull
                            [ "!#{id}", routes.repo_pull_request_path(*repo_params, target.iid), target.title ]
                          when :commit
                            [ target.short_id, routes.repo_commit_path(*repo_params, target.id), target.title ]
                          end
      attrs = { href:, class: "gfm gfm-#{kind == :pull ? 'pull_request' : kind}" }
      attrs[:title] = title if title.present?
      attrs['data-username'] = target.username if kind == :user
      @doc.document.create_element('a', text, attrs)
    end

    def repo
      @context[:repo]
    end

    # The context team, else the team owning the repo
    def team
      return @team if defined?(@team)

      @team = if @context[:team].is_a?(Team) then @context[:team]
              elsif repo.try(:team_scoped?) && repo.team.is_a?(Team) then repo.team
              end
    end

    def current_user
      @context[:current_user]
    end

    def repo_params
      [ repo.namespace.path, repo.path ]
    end

    def routes
      Gitskiff::Routes.url_helpers
    end
  end
end
