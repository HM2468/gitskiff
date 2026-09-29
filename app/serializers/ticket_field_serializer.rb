# frozen_string_literal: true

# Dynamic ticket field definition. `options` is only set for enum /
# multi_enum fields; their stored values are option ids.
class TicketFieldSerializer
  include Alba::Resource

  OPTION_TYPES = %w[enum multi_enum].freeze

  attributes :id, :field_key, :api_key, :value_type, :is_system, :is_required, :is_hidden,
             :searchable, :sortable, :sort, :placeholder, :default_value
  attribute(:name) { |o| o.display_name }
  attribute(:options) do |o|
    next nil unless OPTION_TYPES.include?(o.value_type)

    parsed = o.options.present? ? (JSON.parse(o.options) rescue []) : []
    parsed.is_a?(Array) ? parsed.map { |opt| { id: opt['id'], value: opt['value'] } } : []
  end
end
