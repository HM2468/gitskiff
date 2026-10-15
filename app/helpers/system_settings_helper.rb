# frozen_string_literal: true

# Read-only JSON preview of a system settings section (admin/system_settings)
module SystemSettingsHelper
  # Same colors as the CodeMirror editor (code_editor_controller.js)
  JSON_TOKEN_CLASSES = {
    key:     'text-[#0550ae]',
    string:  'text-[#0a3069]',
    literal: 'text-[#0550ae]',
    null:    'text-gray-400'
  }.freeze

  # Every effective value of the record's section as highlighted JSON lines.
  # Values not saved in the row are dimmed and marked as the settings.yml default.
  def system_setting_json_preview(record)
    fields = record.section.fields.values
    lines = fields.each_with_index.map do |field, index|
      current = record.display_value(field)
      saved   = record.saved?(field)
      parts = [
        '  ',
        tag.span(JSON.generate(field.name.to_s), class: JSON_TOKEN_CLASSES[:key]),
        ': ',
        tag.span(JSON.generate(current), class: JSON_TOKEN_CLASSES[json_token_type(current)]),
        (',' if index < fields.size - 1)
      ]
      parts << tag.span("  // #{t('admin.system_settings.json.default')}", class: 'text-gray-400 italic') unless saved
      tag.div(safe_join(parts.compact), class: ('text-gray-500 opacity-70' unless saved))
    end
    safe_join([ tag.div('{'), *lines, tag.div('}') ])
  end

  private

  def json_token_type(value)
    case value
    when nil    then :null
    when String then :string
    else :literal
    end
  end
end
