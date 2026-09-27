# frozen_string_literal: true

# Preload `ticket_state_set` for lists: set_name reads it per row.
class TicketStateSerializer
  include Alba::Resource

  attributes :id, :ticket_state_set_id, :phase, :color, :icon, :serial, :is_system

  attribute(:title) { |o| o.display_title }
  attribute(:set_name) { |o| o.ticket_state_set&.display_name }
end
