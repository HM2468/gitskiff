# frozen_string_literal: true

# Loads @team and @issue for /namespaces/:namespace_path/repos/:repo_path/issues[/:ident]
# (after Api::V2::RepoScoped has loaded @repo). Same rules as the Web
# RepoIssuesController: issues need a team repo with issues enabled (404
# otherwise); unknown, deleted or unreadable issues answer 404.
module Api::V2::Repos::IssueScoped
  extend ActiveSupport::Concern

  included do
    # Inactive or role-less members fail inside the ticket policy scope
    rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :forbidden
  end

  private

  def load_issue_team
    @team = @repo.team if @repo.team_scoped? && @repo.issue_enabled?
    not_found unless @team
  end

  def load_issue
    @issue = find_issue(params[:ident])
    not_found unless @issue && can?(current_user, :read_ticket, @issue)
  end

  def find_issue(ident)
    @repo.issues.active.includes(*Api::V2::Teams::TicketsController::DETAIL_INCLUDES).find_by(ident:)
  end
end
