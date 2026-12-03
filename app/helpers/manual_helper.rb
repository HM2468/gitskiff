# frozen_string_literal: true

module ManualHelper
  MANUAL_INLINE_TAGS = %w[code strong em a br].freeze

  # Text of a manual article (config/locales/manuals.*.yml) with its few
  # inline tags kept; anything else is stripped
  def manual_inline(text)
    sanitize(text.to_s, tags: MANUAL_INLINE_TAGS, attributes: %w[href])
  end
end
