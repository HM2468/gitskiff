# frozen_string_literal: true

module Search
  module Highlight
    START = "\u0001"
    STOP = "\u0002"
    OPTIONS = "StartSel=#{START}, StopSel=#{STOP}, MaxFragments=2, MaxWords=30, MinWords=10, FragmentDelimiter= … "

    MARK = /\u0001([^\u0001\u0002]*)\u0002/

    def self.render(headline)
      ERB::Util.html_escape(headline.to_s).gsub(START, '<mark>').gsub(STOP, '</mark>').html_safe
    end

    # render, highlighting one contiguous span per phrase match.
    # ts_headline marks every occurrence of every query lexeme inside the
    # chosen fragments — for 'mcp <-> work' a lone "MCP" next to the
    # marked "MCP works" lights up too. Marks survive only when they
    # chain into a full phrase: each lexeme in order, consecutive marks
    # spaced exactly like the query's word gaps. A marked word matches
    # its lexeme as a case-insensitive prefix (stemming mostly truncates
    # suffixes: 'works' / 'working' → 'work'). Each chain becomes one
    # span covering the words between, and the query's surrounding stop
    # words ('How' in 'How MCP works' is invisible to PG but part of what
    # the user searched for) are absorbed when the adjacent document
    # words really are those stop words.
    def self.render_phrase(headline, lexemes, gaps, leading_stops = [], trailing_stops = [])
      string = headline.to_s
      return render(string) if lexemes.empty?

      marks = string.to_enum(:scan, MARK).map { Regexp.last_match }
      return render(string) if marks.empty?

      positions, cursor, words = [], 0, 0
      marks.each do |mark|
        words += word_count(string[cursor...mark.begin(0)])
        positions << words
        words += word_count(mark[1])
        cursor = mark.end(0)
      end
      spans = marks.each_index.filter_map { |start| phrase_span(marks, positions, lexemes, gaps, start) }
      spans = merge_spans(
        spans.map { |begin_index, end_index|
          [ absorb_before(string, begin_index, leading_stops), absorb_after(string, end_index, trailing_stops) ]
        }
      )
      rebuilt = +''
      cursor = 0
      spans.each do |begin_index, end_index|
        rebuilt << string[cursor...begin_index].delete(START + STOP) <<
          START << string[begin_index...end_index].delete(START + STOP) << STOP
        cursor = end_index
      end
      render(rebuilt << string[cursor..].to_s.delete(START + STOP))
    end

    # Character span [begin, end) of the phrase starting at marks[start],
    # or nil when the marks do not chain into the full phrase.
    def self.phrase_span(marks, positions, lexemes, gaps, start)
      return unless marks[start][1].downcase.start_with?(lexemes.first)

      chain = [ start ]
      gaps.each_with_index do |gap, index|
        wanted = positions[chain.last] + gap
        nxt = (chain.last + 1...marks.length).find do |candidate|
          positions[candidate] == wanted && marks[candidate][1].downcase.start_with?(lexemes[index + 1])
        end
        return unless nxt
        chain << nxt
      end
      [ marks[chain.first].begin(0), marks[chain.last].end(0) ]
    end

    # Move a span boundary outward over stop words: the word just outside
    # the span is absorbed when it equals the next stop-word token
    # (markup characters like ** around the word are tolerated).
    def self.absorb_before(string, index, stops)
      stops.reverse_each do |stop|
        match = string[0...index].match(/([A-Za-z0-9’']+)[^\sA-Za-z0-9]*\s*\z/)
        return index unless match && match[1].downcase == stop
        index = match.begin(1)
      end
      index
    end

    def self.absorb_after(string, index, stops)
      stops.each do |stop|
        match = string[index..].match(/\A\s*[^\sA-Za-z0-9]*\s*([A-Za-z0-9’']+)/)
        return index unless match && match[1].downcase == stop
        index += match.end(1)
      end
      index
    end

    def self.merge_spans(spans)
      merged = []
      spans.sort.each do |begin_index, end_index|
        last = merged.last
        if last && begin_index <= last[1]
          last[1] = end_index if end_index > last[1]
        else
          merged << [ begin_index, end_index ]
        end
      end
      merged
    end

    # ts_headline counts word tokens; punctuation-only scraps are not words.
    def self.word_count(text)
      text.to_s.split.count { |token| token.match?(/\w/) }
    end

    def self.substring(body, query)
      body = body.to_s.delete(START + STOP)
      index = body.downcase.index(query.to_s.downcase)
      return render(body.first(120)) unless index && query.present?

      first = [ index - 60, 0 ].max
      last = index + query.length
      render(
        (first.positive? ? '… ' : '') + body[first...index] + START +
        body[index...last] + STOP + body[last, 60].to_s +
        (last + 60 < body.length ? ' …' : '')
      )
    end
  end
end
