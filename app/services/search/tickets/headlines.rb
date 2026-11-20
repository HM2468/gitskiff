# frozen_string_literal: true

module Search
  module Tickets
    # Search-hit marking for the ticket list: one snapshot fetch for the
    # current page produces, per ticket, the title with the matched phrase
    # marked and a one-line body snippet (single fragment) for matches that
    # live in the description. Full-text queries run the exact KB pipeline
    # — ts_headline, then Highlight.render_phrase with the query's lexemes,
    # gaps and absorbed stop words, chain validation via a Highlight::Lexicon
    # (one batched PG lexize of every marked word) — so derivations like
    # deployment -> deploy mark exactly as PG stems them. Substring queries
    # mark the literal text. Tickets without a snapshot row (personal-repo
    # issues) stay unmarked; snippet is nil unless the body matched.
    class Headlines
      # One short fragment for a single-line table snippet; titles keep the
      # KB fragment options so long titles are not truncated by marking.
      SNIPPET_OPTIONS = "StartSel=#{Highlight::START}, StopSel=#{Highlight::STOP}, " \
                        'MaxFragments=1, MaxWords=24, MinWords=8, FragmentDelimiter= … '.freeze

      UNMARKED = { title: nil, snippet: nil }.freeze

      def initialize(team:, query:)
        @team = team
        @query = query
      end

      # { ticket_id => { title: html, snippet: html or nil } }; title nil
      # when the ticket has no snapshot row (renders the plain title).
      def call(tickets)
        ids = tickets.map(&:id)
        return {} if ids.empty? || !%i[fulltext substring].include?(@query.mode)

        snapshot = TicketSearch.where(team_id: @team.id, ticket_id: ids).index_by(&:ticket_id)
        return {} if snapshot.empty?

        marks = tickets.to_h { |ticket| [ ticket.id, snapshot[ticket.id] ? raw_marks(snapshot[ticket.id]) : UNMARKED ] }
        return marks if @query.mode == :substring

        lexicon = Highlight::Lexicon.new(marks.values.flat_map { |mark| marked_words(mark[:title]) + marked_words(mark[:snippet]) })
        marks.each { |id, raw| marks[id] = render_marks(raw, lexicon) unless raw.equal?(UNMARKED) }
      end

      private

      # Per-row raw marks: full-text queries keep the ts_headline outputs
      # (START/STOP marks in place, rendered by render_marks below); substring
      # queries render the literal marking directly.
      def raw_marks(row)
        if @query.mode == :fulltext
          { title: headline(row.title, Highlight::OPTIONS), snippet: headline(row.body, SNIPPET_OPTIONS) }
        else
          { title: Highlight.render(literal_marked(row.title)), snippet: literal_snippet(row.body) }
        end
      end

      def render_marks(raw, lexicon)
        leading, trailing = @query.phrase_stop_words
        title = Highlight.render_phrase(raw[:title], @query.phrase_lexemes, @query.phrase_gaps, leading, trailing, lexicon:)
        snippet = Highlight.render_phrase(raw[:snippet], @query.phrase_lexemes, @query.phrase_gaps,
                                          leading, trailing, lexicon:)
        { title:, snippet: (snippet if snippet.include?('<mark>')) }
      end

      def marked_words(headline_text)
        headline_text.to_s.scan(Highlight::MARK).map { |match| match[0] }
      end

      # ts_headline output for one text. The tsquery is already quoted by
      # Search::Query#tsquery_sql and the options are trusted constants.
      def headline(text, options)
        ActiveRecord::Base.connection.select_value(
          ActiveRecord::Base.sanitize_sql_array(
            [ "SELECT ts_headline('english', ?, #{@query.tsquery_sql}, ?)", text.to_s, options ]
          )
        ).to_s
      end

      # Full title with every case-insensitive occurrence of the literal
      # query wrapped in marker characters; Highlight.render escapes the
      # text and turns the markers into <mark> tags.
      def literal_marked(text)
        text.to_s.gsub(/(#{Regexp.escape(@query.text)})/i) { "#{Highlight::START}#{Regexp.last_match(1)}#{Highlight::STOP}" }
      end

      def literal_snippet(body)
        body = body.to_s
        return nil unless body.downcase.include?(@query.text.downcase)

        Highlight.substring(body, @query.text)
      end
    end
  end
end
