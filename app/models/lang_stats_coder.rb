# frozen_string_literal: true

# Custom coder for the repos.lang_stats column.
#
# Legacy data was double-serialized: the array was first converted to YAML and
# then stored again through ActiveRecord's serialize, producing a YAML literal
# block scalar wrapping another YAML document, e.g.:
#
#   --- |
#     ---
#     - :language: Python
#       ...
#
# This coder transparently handles both the old double-encoded format and any
# future single-encoded format, so we never need to migrate the column.
class LangStatsCoder
  def self.dump(obj)
    return nil if obj.nil?
    obj.to_yaml
  end

  def self.load(raw)
    return [] if raw.blank?

    # Legacy data has literal \n instead of real newlines
    normalized = raw.include?('\n') ? raw.gsub('\n', "\n").gsub('\"', '"') : raw

    parsed = Psych.safe_load(normalized, permitted_classes: [ Symbol ])

    # Double-encoded: outer parse returned another YAML string
    if parsed.is_a?(String)
      inner = parsed.include?('\n') ? parsed.gsub('\n', "\n").gsub('\"', '"') : parsed
      parsed = Psych.safe_load(inner, permitted_classes: [ Symbol ])
    end

    Array.wrap(parsed).map do |item|
      item.transform_keys { |k| k.is_a?(Symbol) ? k : k.to_sym }
    end
  rescue Psych::Exception
    []
  end
end
