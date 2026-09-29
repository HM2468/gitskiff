# frozen_string_literal: true

# One dynamic field value of a ticket. `value` is typed by `value_type`
# (TicketFieldValue#typed_value): number, date-time, boolean, user / option /
# relation id, option id array or text.
class TicketFieldValueSerializer
  include Alba::Resource

  attributes :field_id
  attribute(:field_key)  { |o| o.ticket_field.field_key }
  attribute(:api_key)    { |o| o.ticket_field.api_key }
  attribute(:name)       { |o| o.ticket_field.display_name }
  attribute(:value_type) { |o| o.ticket_field.value_type }
  # value_num is a BigDecimal, which Rails would encode as a JSON string
  attribute(:value) do |o|
    value = o.typed_value
    value.is_a?(BigDecimal) ? (value.frac.zero? ? value.to_i : value.to_f) : value
  end
end
