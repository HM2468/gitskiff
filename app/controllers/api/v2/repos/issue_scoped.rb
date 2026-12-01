# frozen_string_literal: true

# Loads @team and @issue for /namespaces/:namespace_path/repos/:repo_path/issues[/:ident]
# (after Api::V2::RepoScoped has loaded @repo). Same rules as the Web
# RepoIssuesController: issues need the repo's issue feature enabled (404
# otherwise); unknown, deleted or unreadable issues answer 404. Personal
# repos run the ticket services for NullTeam + the repo
# (Tickets::PersonalRepoSupport, via #ticket_service_params).
module Api::V2::Repos::IssueScoped
  extend ActiveSupport::Concern

  included do
    # Inactive or role-less members fail inside the ticket policy scope
    rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :forbidden
  end

  private

  def load_issue_team
    return not_found unless @repo.issue_enabled?

    @team = @repo.team_scoped? ? @repo.team : NullTeam::INSTANCE
  end

  def ticket_service_params(extra = {})
    extra.merge(repo: @repo)
  end

  # Team repos use the team's `issue` type, personal repos the global repo_issue type
  def issue_type
    @issue_type ||= if @repo.team_scoped?
                      TicketType.for_team(@team).find_by(type_name: TicketType::TICKET_TYPE_ISSUE)
                    else
                      TicketType.personal_repo_issue.first
                    end
  end

  def load_issue
    @issue = find_issue(params[:ident])
    not_found unless @issue && can?(current_user, :read_ticket, @issue)
  end

  def find_issue(ident)
    @repo.issues.active.includes(*Api::V2::Teams::TicketsController::DETAIL_INCLUDES).find_by_ident(ident)
  end
end
