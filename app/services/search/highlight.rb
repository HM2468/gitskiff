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
    # spaced exactly like the query's word gaps, each marked word lexizing
    # to its lexeme (word_matches?, below — PG's stemming remainders, not
    # a bare prefix; a Highlight::Lexicon answers exactly via PG instead).
    # Each chain becomes one span covering the words between, and the
    # query's surrounding stop words ('How' in 'How MCP works' is
    # invisible to PG but part of what the user searched for) are absorbed
    # when the adjacent document words really are those stop words.
    def self.render_phrase(headline, lexemes, gaps, leading_stops = [], trailing_stops = [], lexicon: nil)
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
      spans = marks.each_index.filter_map { |start| phrase_span(marks, positions, lexemes, gaps, start, lexicon) }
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
    def self.phrase_span(marks, positions, lexemes, gaps, start, lexicon = nil)
      return unless matches?(marks[start][1], lexemes.first, lexicon)

      chain = [ start ]
      gaps.each_with_index do |gap, index|
        wanted = positions[chain.last] + gap
        nxt = (chain.last + 1...marks.length).find do |candidate|
          positions[candidate] == wanted && matches?(marks[candidate][1], lexemes[index + 1], lexicon)
        end
        return unless nxt
        chain << nxt
      end
      [ marks[chain.first].begin(0), marks[chain.last].end(0) ]
    end

    def self.matches?(word, lexeme, lexicon = nil)
      return lexicon.matches?(word, lexeme) if lexicon

      word_matches?(word, lexeme)
    end

    # Whether PG's english config lexizes the word to the lexeme. Probed on
    # PG 18: stemming truncates exactly these suffixes (hooks / hooked /
    # hooking / fired / created / quickly → hook / hook / hook / fire /
    # creat / quick; hooker and faster keep their form), doubles the final
    # consonant after -ing / -ed (running → run, stopped → stop), swaps a
    # trailing y for i (study / policy → studi / polici) and does not
    # restore a dropped e (sizing → size). A bare case-insensitive prefix
    # is not enough — it would also pass 'Gitaly' for 'git' and
    # 'HookService' for 'hook', which PG never lexizes that way.
    #
    # Approximation only: R1/R2-region suffixes like -ment
    # (deployment → deploy, but statement stays whole) are not modeled —
    # server-side callers resolve exactly through a Highlight::Lexicon.
    WORD_SUFFIXES = %w[es ed ing s d e ly].freeze

    def self.word_matches?(word, lexeme)
      bare = word.to_s.downcase.gsub(/\A[^a-z0-9]+|[^a-z0-9]+\z/, '')
      return false if bare.empty?

      [ bare, bare.sub(/['’]s\z/, '') ].each do |form|
        return true if form == lexeme
        return true if lexeme.end_with?('i') && form == lexeme[0..-2] + 'y'
      end
      WORD_SUFFIXES.any? do |suffix|
        next false unless bare.end_with?(suffix)

        stem = bare[0...-suffix.length]
        stem == lexeme ||
          stem == lexeme + lexeme[-1] ||
          (lexeme.end_with?('e') && stem == lexeme[0..-2]) ||
          (lexeme.end_with?('i') && stem == lexeme[0..-2] + 'y')
      end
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
    # Hyphenated compounds count once per part ('git-based' is two words):
    # PG indexes each '-'-joined part as its own lexeme position, so the
    # gap arithmetic between marks must see the parts too — otherwise
    # 'git-based hook' would read as adjacent and chain like 'git hook'.
    def self.word_count(text)
      text.to_s.split.flat_map { |token| token.split('-') }.count { |word| word.match?(/\w/) }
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
