# frozen_string_literal: true

# Body parsing and API write rules shared by the team ticket and repo issue
# endpoints. The including controller defines `ticket_parent_scope` (tickets a
# new ticket may hang under; nil when sub-tickets are not supported) and
# `ticket_service_params` (extra ticket service params, e.g. the personal
# repo). On top of the Web permissions checked by the
# ticket services, the API only lets the author update or delete a ticket, and
# a delete (always permanent) is refused while a descendant has another author.
module Api::V2::TicketWritable
  extend ActiveSupport::Concern

  # Structural fields: exposed as the top-level title / description
  CORE_FIELD_KEYS = [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ].freeze

  # Body errors collected before calling the ticket services
  class InvalidParams < StandardError
    attr_reader :details

    def initialize(details)
      @details = details
      super('Invalid parameters')
    end
  end

  included do
    rescue_from InvalidParams, with: ->(e) { validation_failed(e.message, e.details) }
  end

  private

  def authorize_ticket_author!(ticket)
    return true if ticket.author_id == current_user.id

    render_error('Only the author can modify this ticket', :forbidden)
    false
  end

  # Permanent delete, sub-tickets included (the recycle bin stays Web-only)
  def destroy_ticket(ticket)
    if Ticket.where(id: ticket.descendant_ids).where.not(author_id: current_user.id).exists?
      return render_error('The ticket has sub-tickets created by other users', :forbidden)
    end

    resp = Tickets::DestroyService.new(@team, current_user,
                                       ticket_service_params(id: ticket.id, hard: true, skip_recycle_bin: true)).call
    return render_service_error(resp) unless resp.success?

    head :no_content
  end

  # Only the keys present in the body, mapped onto the ticket service params.
  # priority_level is the TicketPriority#level stored in tickets.priority_id;
  # a null assignee_id unassigns (0), a null sprint_id clears the sprint.
  def ticket_attrs(type)
    errors = {}
    attrs = params.permit(:title, :description, :state_id, :sprint_id, collaborator_ids: []).to_h
    attrs['collaborator_ids'] = [] if params.key?(:collaborator_ids) && params[:collaborator_ids].nil?
    attrs['assignee_id'] = params[:assignee_id].presence || 0 if params.key?(:assignee_id)
    attrs['sprint_id'] = nil if params.key?(:sprint_id) && params[:sprint_id].nil?

    if params.key?(:priority_level)
      level = params[:priority_level]
      if level.nil? || type&.ticket_priorities&.exists?(level: level.to_i)
        attrs['priority_id'] = level.to_i
      else
        errors[:priority_level] = [ 'is invalid' ]
      end
    end

    # Sub-tickets may only hang under a readable ticket of ticket_parent_scope (create only)
    if action_name == 'create' && params[:parent_ident].present? && ticket_parent_scope
      parent = ticket_parent_scope.find_by(ident: params[:parent_ident])
      if parent && can?(current_user, :read_ticket, parent)
        attrs['parent_id'] = parent.id
      else
        errors[:parent_ident] = [ 'is invalid' ]
      end
    end

    raise InvalidParams, errors if errors.any?

    attrs.symbolize_keys
  end

  # field_values: { "<api_key>": value } => [{ field_id:, value: }]. Each value
  # is checked on its own first (TicketFields::ValidateService) so errors are
  # keyed by field; null clears a value.
  def field_value_params(type)
    raw = params[:field_values]
    return [] if raw.nil?
    raise InvalidParams, { field_values: [ 'must be an object' ] } unless raw.respond_to?(:to_unsafe_h)

    fields = type ? type.ticket_fields.where.not(field_key: CORE_FIELD_KEYS).index_by(&:api_key) : {}
    errors = {}
    values = raw.to_unsafe_h.filter_map do |key, value|
      field = fields[key]
      next errors["field_values.#{key}"] = [ 'is unknown' ] unless field

      # false would read as blank (and clear the value) further down
      fv = { field_id: field.id, value: value == false ? 'false' : value }
      validate_field_value(field, fv, errors)
      fv
    end
    raise InvalidParams, errors if errors.any?

    values
  end

  def validate_field_value(field, fv, errors)
    TicketFields::ValidateService.new(field_set_id: field.ticket_field_set_id, ticket_field_values: [ fv ],
                                      validate_values: true).validate!
  rescue TicketFields::FieldCommonError => e
    errors["field_values.#{field.api_key}"] = [ e.message ]
  end
end
