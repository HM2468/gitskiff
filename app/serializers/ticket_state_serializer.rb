class TicketStateSerializer
  include Alba::Resource

  attributes :id, :preset, :category, :color, :icon, :serial, :is_system

  attribute(:title) { |o| o.display_title }
end
