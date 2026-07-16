class TicketPrioritySerializer
  include Alba::Resource

  attributes :id, :preset, :preset_name, :level, :color, :icon, :serial, :is_system

  attribute(:name) { |o| o.display_name }
end
