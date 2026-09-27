# frozen_string_literal: true

# Ticket type (field set) summary. The `with_fields` trait adds the type's
# dynamic field definitions (preload `ticket_fields`).
class TicketTypeSerializer
  include Alba::Resource

  attributes :id, :type_name, :color, :is_system, :visible, :serial, :ident_prefix,
             :ticket_state_set_id, :ticket_priority_set_id
  attribute(:name) { |o| o.display_name }
  # Semantic icon keys resolve to the raw remix class so clients can render
  # <i class="..."> directly.
  attribute(:icon) do |o|
    key = o.icon.to_s
    next nil if key.blank?

    key.start_with?('ri-') ? key : UiIconsHelper::REMIX_ICONS[key.to_sym]
  end

  trait :with_fields do
    attribute(:fields) { |o| TicketFieldSerializer.new(o.ticket_fields.sort_by { |f| [ f.sort.to_i, f.id ] }).to_h }
  end
end
