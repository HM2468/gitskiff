# frozen_string_literal: true

module Mentions
  # Users offered by the @mention autocomplete of a comment on target (Ticket
  # or PullRequest): the people around it, never a search over every account.
  #
  #   Mentions::CandidatesService.new(ticket, current_user, q: 'ali').call
  #   # => ServiceResponse, payload { users: [User, ...] }
  #
  # The pool is the target's team members (by active membership), the repo
  # members and the repo creator; CI bot accounts and current_user (one does
  # not mention oneself) are left out. Every matching field goes into one OR
  # query, so a user hit by several fields (username and email, say) is still
  # one row: username prefix first, then username, display name or team remark
  # containing the query, and the primary email from EMAIL_MIN_QUERY_LENGTH
  # chars — shorter fragments would match half the address space of every
  # domain. An empty query lists the target's participants first. Only users
  # who can read the target are returned, and the response never echoes the
  # email or remark that matched. The caller checks that current_user may
  # comment on the target.
  class CandidatesService < Service::Base
    MAX_QUERY_LENGTH = 35
    EMAIL_MIN_QUERY_LENGTH = 3

    # Response body of the candidates endpoints: the user_dropdown_list shape
    # plus the username to insert. avatar_color is called with the display name
    # (the controllers pass helpers.ui_avatar_color, as the other user lists do).
    def self.json(users, avatar_color:)
      items = users.map do |user|
        name = user.name.presence || user.username
        { id: user.id, username: user.username, name:, avatar_url: user.avatar_url, avatar_color: avatar_color.call(name) }
      end
      { items:, total: items.size }
    end

    def initialize(target, current_user, params = {})
      @target       = target
      @current_user = current_user
      @params       = params
    end

    def call
      users = scope.limit(PAGE_SIZE_ML * 2).to_a
      success(payload: { users: Eligibility.new(@target).readable(users).first(PAGE_SIZE_MD) })
    end

    private

    def scope
      users = User.active.where(id: pool_ids).where.not(id: bot_ids)
      users = users.where.not(id: current_user.id) if current_user
      return users.order(Arel.sql(participants_first)) if query.blank?

      users.where(*match_conditions).order(Arel.sql(username_prefix_first))
    end

    # All field matches as one OR — a single query keeps one row per user
    # however many fields matched. Email joins only from
    # EMAIL_MIN_QUERY_LENGTH chars, so a 1–2 char fragment cannot sweep the
    # pool by domain; shorter queries keep the pre-email SQL shape.
    def match_conditions
      conditions = [
        'LOWER(users.username) LIKE :contains',
        'LOWER(users.name) LIKE :contains',
        'users.id IN (:remarked)',
      ]
      conditions << 'LOWER(users.email) LIKE :contains' if query.length >= EMAIL_MIN_QUERY_LENGTH

      [ conditions.join(' OR '), { contains: "%#{like(query)}%", remarked: remark_matches } ]
    end

    def query
      @query ||= params[:q].to_s.strip.downcase.delete_prefix('@').first(MAX_QUERY_LENGTH)
    end

    def like(text) = User.sanitize_sql_like(text)

    def team
      @team ||= (@target.team if @target.respond_to?(:team) && @target.team.is_a?(Team)) ||
                (repo.team if repo&.team_scoped? && repo.team.is_a?(Team))
    end

    def repo
      @repo ||= @target.repo if @target.respond_to?(:repo)
    end

    # Subquery of every user id in the pool
    def pool_ids
      sources = []
      sources << team.all_team_members.where(active: true).select(:user_id) if team
      if repo
        sources << repo.repo_members.select(:user_id)
        sources << User.where(id: repo.creator_id).select(:id) if repo.creator_id
      end
      return User.none.select(:id) if sources.empty?

      sources.map { |ids| User.where(id: ids) }.reduce(:or).select(:id)
    end

    def bot_ids
      Cicd::Integration.where.not(bot_user_id: nil).select(:bot_user_id)
    end

    def remark_matches
      return User.none.select(:id) unless team

      team.all_team_members.where('LOWER(remark) LIKE ?', "%#{like(query)}%").select(:user_id)
    end

    def username_prefix_first
      User.sanitize_sql_array([ 'CASE WHEN LOWER(users.username) LIKE ? THEN 0 ELSE 1 END, LOWER(users.username)',
                                "#{like(query)}%" ])
    end

    def participants_first
      ids = participant_ids
      return 'LOWER(users.username)' if ids.empty?

      User.sanitize_sql_array([ 'CASE WHEN users.id IN (?) THEN 0 ELSE 1 END, LOWER(users.username)', ids ])
    end

    # Author, assignee, reviewers and the latest commenters of the target
    def participant_ids
      ids = [ @target.try(:author_id), @target.try(:assignee_id) ]
      ids.concat(@target.reviewer_users.pluck(:id)) if @target.respond_to?(:reviewer_users)
      ids.concat(Comment.where(target: @target).order(id: :desc).limit(PAGE_SIZE_LG).pluck(:author_id))
      ids.compact.uniq
    end
  end
end
