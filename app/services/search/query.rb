# frozen_string_literal: true

module Search
  class Query
    MAX_LENGTH = 200
    CJK = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/

    attr_reader :text, :mode

    def initialize(raw, ticket: false)
      @text = raw.to_s.strip.first(MAX_LENGTH)
      @mode = if text.blank?
        :none
      elsif ticket && text.match?(/\A(?:#\d+|#?[A-Z][A-Z0-9]{5}|[A-Za-z][\w]*-\d+)\z/)
        :ident
      elsif text.match?(CJK)
        :substring
      elsif ActiveRecord::Base.connection.select_value(
        ActiveRecord::Base.sanitize_sql_array([
          "SELECT numnode(websearch_to_tsquery('english', ?))", text
        ])
      ).to_i.zero?
        :substring
      else
        :fulltext
      end
    end

    def pattern
      "%#{ActiveRecord::Base.sanitize_sql_like(text)}%"
    end
  end
end
