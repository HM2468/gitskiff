# frozen_string_literal: true

module Tickets
  # Lets a team ticket service also serve personal-repo issues: callers pass
  # NullTeam as the team and the repo as params[:repo]. Tickets then live in
  # the repo instead of the team, use the global repo_issue type, and the
  # team-only features (sprints, team members, team templates) fall away.
  module PersonalRepoSupport
    private

    def accepts_personal_repo?(team, params)
      team.is_a?(NullTeam) && params[:repo].is_a?(Repo) && !params[:repo].team_scoped?
    end

    def personal_repo? = !team.is_a?(Team)

    def personal_repo = params[:repo]

    # Where tickets are looked up and built (team_id 0 for personal repos)
    def ticket_scope
      personal_repo? ? personal_repo.issues.where(team_id: team.id) : team.tickets
    end

    def ticket_type_scope
      personal_repo? ? TicketType.personal_repo_issue : TicketType.for_team(team)
    end

    def sprint_scope
      personal_repo? ? Sprint.none : team.sprints
    end

    # Assignee / collaborator / user-field candidates
    def member_users
      return personal_repo.can_assignee_users if personal_repo?

      team.team_members.includes(:user).select(&:active?).filter_map(&:user)
    end
  end
end
