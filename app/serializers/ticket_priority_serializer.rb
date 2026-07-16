class TicketPrioritySerializer
  include Alba::Resource

  attributes :id, :ticket_priority_set_id, :level, :color, :icon, :serial, :is_system

  attribute(:name) { |o| o.display_name }
  attribute(:set_name) { |o| o.ticket_priority_set.display_name }
end
