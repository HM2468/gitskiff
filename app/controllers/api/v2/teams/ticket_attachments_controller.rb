# frozen_string_literal: true

# Attachments of a team ticket. Same read rules as the ticket itself; repo
# issues answer 404 here (use the repo issue attachments). Uploading needs
# edit permission on the ticket.
class Api::V2::Teams::TicketAttachmentsController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::Attachable

  # Inactive or role-less members fail inside the ticket policy scope
  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :not_found

  private

  def load_attachable
    @attachable = @team.tickets.active.where(repo_id: [ nil, 0 ]).find_by_team_ident(@team, params[:ident])
    not_found unless @attachable && can?(current_user, :read_ticket, @attachable)
  end

  def attachable_writable? = can?(current_user, :modify_ticket, @attachable)

  def attachment_storage = { repo: nil, team: @team }

  def attachment_location(file)
    api_v2_team_ticket_attachment_url(params[:team_namespace], @attachable.ident, file.id)
  end
end
