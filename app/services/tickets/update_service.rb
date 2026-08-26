# frozen_string_literal: true

module Tickets
  class UpdateService < Service::TeamBase
    # Main content changes require the stronger :update_main permission;
    # plain attribute changes only need :update.
    MAIN_ATTRS  = %i[title description state_id field_set_id].freeze
    PLAIN_ATTRS = %i[priority_id assignee_id parent_id label_ids collaborator_ids].freeze
    ALL_ATTRS   = (MAIN_ATTRS + PLAIN_ATTRS).freeze

    def call
      ticket = find_ticket!

      attrs = ticket_params
      return error('Nothing to update', http_status: 422) if attrs.blank? && field_value_params.blank?

      return error('You do not have permission to update this ticket', http_status: 403) unless can_update?(ticket, attrs)

      if attrs.key?(:state_id) && attrs[:state_id].to_s != ticket.state_id.to_s
        return error('Invalid ticket state', http_status: 422) unless valid_state?(ticket, attrs[:state_id])
      end

      validate_field_values!(ticket)

      ActiveRecord::Base.transaction do
        ticket.updated_by = current_user
        ticket.update!(attrs)

        if field_value_params.present?
          ::Tickets::CustomizeService.new(ticket, field_value_params, team).update_extra
        end
      end

      success(payload: { ticket: ticket }, message: success_message(ticket, attrs))
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence.presence || e.message)
    rescue ActiveRecord::RecordNotFound
      error('Ticket not found', http_status: 404)
    rescue TicketFields::FieldCommonError => e
      error(e.message)
    end

    private

    def find_ticket!
      team.tickets.active.find(params[:id])
    end

    def can_update?(ticket, attrs)
      needs_main = (attrs.keys.map(&:to_sym) & MAIN_ATTRS).any? || field_value_params.present?
      if needs_main
        can?(current_user, :update_main, ticket)
      else
        can?(current_user, :update, ticket)
      end
    end

    def valid_state?(ticket, state_id)
      ticket.ticket_type&.ticket_state_set&.ticket_states&.exists?(id: state_id.to_i)
    end

    def validate_field_values!(ticket)
      return if field_value_params.blank?

      ::TicketFields::ValidateService.new(
        field_set_id: ticket.field_set_id,
        ticket_field_values: field_value_params,
        validate_values: params[:validate_values] != false
      ).validate!
    end

    def field_value_params
      params[:ticket_field_values].presence || []
    end

    def ticket_params
      (params[:ticket] || {}).slice(*ALL_ATTRS)
    end

    ATTR_MESSAGE_KEYS = {
      title: 'tickets.form.updated_title',
      description: 'tickets.form.updated_description',
      state_id: 'tickets.form.updated_state',
      priority_id: 'tickets.form.updated_priority',
      assignee_id: 'tickets.form.updated_assignee',
      collaborator_ids: 'tickets.form.updated_collaborators'
    }.freeze

    # Names the single thing that changed when the request touched exactly
    # one ticket attribute or one custom field; falls back to a generic
    # message for multi-attribute saves (e.g. bulk field updates).
    def success_message(ticket, attrs)
      return field_message(ticket) if attrs.blank?
      return I18n.t('tickets.form.updated') if field_value_params.present? || attrs.keys.size > 1

      key = ATTR_MESSAGE_KEYS[attrs.keys.first.to_sym]
      key ? I18n.t(key) : I18n.t('tickets.form.updated')
    end

    def field_message(ticket)
      return I18n.t('tickets.form.updated') if field_value_params.size != 1

      field = ticket.ticket_type&.ticket_fields&.find_by(id: field_value_params.first[:field_id])
      field ? I18n.t('tickets.form.updated_field', field: field.display_name) : I18n.t('tickets.form.updated_fields')
    end
  end
end
