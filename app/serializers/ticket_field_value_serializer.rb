# frozen_string_literal: true

# One dynamic field value of a ticket. `value` is typed by `value_type`
# (TicketFieldValue#typed_value): number, date-time, boolean, user / option /
# relation id, option id array or text.
class TicketFieldValueSerializer
  include Alba::Resource

  attributes :field_id
  attribute(:field_key)  { |o| o.ticket_field.field_key }
  attribute(:name)       { |o| o.ticket_field.display_name }
  attribute(:value_type) { |o| o.ticket_field.value_type }
  attribute(:value)      { |o| o.typed_value }
end
