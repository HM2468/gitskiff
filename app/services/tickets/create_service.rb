# frozen_string_literal: true

module Tickets
  class CreateService
    def initialize(repo, current_user, ticket_params)
      @repo, @ticket_params, @current_user = repo, ticket_params, current_user
    end

    def execute
      ticket = @repo.tickets.new(@ticket_params)
      ticket.author = @current_user
      ticket.updated_by = @current_user

      des_valid_res, err_msg = validate_ticket_description_by_template(ticket)
      return ticket, :description_valid_fail, err_msg unless des_valid_res

      if ticket.save
        [ ticket, :success, '' ]
      else
        [ ticket, :fail, ticket.errors.full_messages.join(', ') ]
      end
    end
  end
end
