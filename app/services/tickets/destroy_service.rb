module Tickets
  class DestroyService < ApplicationService
    attr_reader :current_user, :params
    def initialize(current_user, params = {})
      @current_user, @params = current_user, params
    end

    def execute(ticket)
      unless ticket
        return ServiceResponse.error(
          message: 'Ticket not found',

          http_status: 404)
      end

      unless can?(current_user, :destroy, ticket)
        return ServiceResponse.error(
          message: 'You do not have permission to write to the document',

          http_status: 401)
      end

      team = ticket.team
      ticket.updated_by = current_user
      if params[:is_ticket_recycle_bin] || ticket.destroy
        EventCreateService.destroy_ticket(ticket)
        if team.present? && params[:request]
          remote_ip = params[:request].headers['X-Forwarded-For'] || params[:request].env['REMOTE_ADDR']
          danger_operation_log(remote_ip, current_user.username, "team ticket(team_path: #{team.path}, team_name: #{team.name}, ticket_title: #{ticket.title}, ticket_id: #{ticket.id})")
        end
        ServiceResponse.success(message: 'Ticket has been successfully deleted')

      end
    end
  end
end
