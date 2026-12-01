# frozen_string_literal: true

# Activities / comments / attachments panel of a personal-repository issue
# (a team ticket's panel is under the team, whether it is bound or not).
class RepoIssueDiscussionsController < RepoResourceController
  before_action :authenticate_user!
  # Panel frames are fragments, not page views
  skip_before_action :set_repo_nav_counts
  skip_after_action  :record_web_view

  include DiscussionActions

  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :render_403

  private

  def load_discussion_subject
    return render_404 unless @repo.issue_enabled? && !@repo.team_scoped?

    @discussion_subject = @repo.issues.find_by(id: params[:id])
    render_404 unless @discussion_subject
  end
end
