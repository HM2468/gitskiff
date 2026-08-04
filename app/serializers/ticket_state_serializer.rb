class TicketStateSerializer
  include Alba::Resource

  attributes :id, :ticket_state_set_id, :category, :color, :icon, :serial, :is_system

  attribute(:title) { |o| o.display_title }
  attribute(:set_name) { |o| o.ticket_state_set.display_name }
end
