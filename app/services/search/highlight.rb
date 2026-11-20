# frozen_string_literal: true

module Search
  module Highlight
    START = "\u0001"
    STOP = "\u0002"
    OPTIONS = "StartSel=#{START}, StopSel=#{STOP}, MaxFragments=2, MaxWords=30, MinWords=10, FragmentDelimiter= … "

    def self.render(headline)
      ERB::Util.html_escape(headline.to_s).gsub(START, '<mark>').gsub(STOP, '</mark>').html_safe
    end

    def self.substring(body, query)
      body = body.to_s.delete(START + STOP)
      index = body.downcase.index(query.to_s.downcase)
      return render(body.first(120)) unless index && query.present?

      first = [index - 60, 0].max
      last = index + query.length
      render(
        (first.positive? ? '… ' : '') + body[first...index] + START +
        body[index...last] + STOP + body[last, 60].to_s +
        (last + 60 < body.length ? ' …' : '')
      )
    end
  end
end
