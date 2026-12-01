# frozen_string_literal: true

# Comments of a team ticket, oldest first. Same rules as the Web discussion
# panel (Discussions::CommentService / TicketPermissions): anyone who can read
# the ticket may comment, only the author edits a comment, deletion follows
# CommentPolicy#destroy! (author or ticket deleter). The thread is flat (no
# replies). Repo issues answer 404 here (use the repo issue comments).
class Api::V2::Teams::TicketCommentsController < Api::V2::BaseController
  include Api::V2::TeamScoped

  requires_scope 'ticket:read'
  requires_scope 'ticket:write', only: %i[create update destroy]

  # Inactive or role-less members fail inside the ticket policy scope
  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :not_found

  before_action :load_ticket

  # GET /api/v2/teams/:team_namespace/tickets/:ident/comments
  def index
    render_collection(@ticket.comments.where(parent_id: nil).includes(:author).reorder(:id), as: :comment)
  end

  # POST /api/v2/teams/:team_namespace/tickets/:ident/comments
  def create
    return body_missing if params[:body].blank?

    result = comment_service.create
    return render_service_error(result) unless result.success?

    comment = result.payload[:comment]
    render_created(comment, as: :comment,
                            location: api_v2_team_ticket_comment_url(params[:team_namespace], @ticket.ident, comment.id))
  end

  # PATCH /api/v2/teams/:team_namespace/tickets/:ident/comments/:id
  def update
    return body_missing if params[:body].blank?

    result = comment_service.update(params[:id])
    return render_service_error(result) unless result.success?

    render_resource(result.payload[:comment], as: :comment)
  end

  # DELETE /api/v2/teams/:team_namespace/tickets/:ident/comments/:id
  def destroy
    result = comment_service.destroy(params[:id])
    return render_service_error(result) unless result.success?

    head :no_content
  end

  private

  def load_ticket
    @ticket = @team.tickets.active.where(repo_id: [ nil, 0 ]).find_by_team_ident(@team, params[:ident])
    not_found unless @ticket && can?(current_user, :read_ticket, @ticket)
  end

  def comment_service
    Discussions::CommentService.new(@ticket, current_user, body: params[:body])
  end

  def body_missing = validation_failed('body is required', { body: [ 'is missing' ] })
end
