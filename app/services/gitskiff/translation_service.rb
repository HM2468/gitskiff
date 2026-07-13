# frozen_string_literal: true

module Gitskiff
  # Translates CJK text to a URL-safe Latin string via pinyin romanisation.
  # Non-CJK input is returned unchanged (after truncation).
  #
  # Usage:
  #   Gitskiff::TranslationService.translate('chinese text')  # => 'chinesetext'
  class TranslationService
    MAX_LENGTH = 30

    class << self
      def translate(text, scene: nil)
        return nil if text.blank?

        result = text =~ /\p{Han}/ ? to_pinyin(text) : text
        return text if result.blank?

        slug = result.downcase.gsub(/\s/, '-').gsub(/[^A-Za-z0-9\-.]/, '')
        slug.length > max_length(scene) ? '' : slug
      end

      private

      def to_pinyin(text)
        PinYin.of_string(text).join('')
      rescue => ex
        Gitskiff::AppLogger.warn("#{name}#to_pinyin failed: #{ex.message}")
        nil
      end

      def max_length(_scene)
        MAX_LENGTH
      end
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
TranslationService = Gitskiff::TranslationService
