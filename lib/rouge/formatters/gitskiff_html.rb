# frozen_string_literal: true

module Rouge
  module Formatters
    class GitskiffHTML < Rouge::Formatters::HTML
      tag 'gitskiff_html'

      # @option opts [String] :css_class ('highlight')
      # @option opts [true/false] :line_numbers (false)
      # @option opts [true/false] :wrap (true)
      #
      # Initialize with options.
      #
      #
      # With line numbers, an excerpt of a file (the code search results) sets
      # :first_line, :line_url (number => href of the number; the rows then
      # carry no ids, a page shows many excerpts) and :selected_lines.
      #
      # Content will be wrapped in a div with the given
      # `:css_class` unless `:wrap` is set to "false".
      def initialize(opts = {})
        @css_class = opts.fetch(:css_class, 'highlight markdown-code-block')
        @language = opts.fetch(:language, '')
        @line_numbers = opts.fetch(:line_numbers, false)
        @wrap = opts.fetch(:wrap, true)
        @first_line = opts.fetch(:first_line, 1)
        @line_url = opts[:line_url]
        @selected_lines = opts.fetch(:selected_lines, [])
      end

      # @yield the html output.
      def stream(tokens, &b)
        if @line_numbers
          stream_with_line_numbers(tokens, &b)
        else
          stream_without_line_numbers(tokens, &b)
        end
      end

      private

      def stream_without_line_numbers(tokens, &b)
        yield "<div class=#{@css_class.inspect}><pre>" if @wrap

        line_number = 1
        token_lines(tokens) do |line|
          yield "\n" unless line_number == 1

          yield %(<span id="LC#{line_number}" class="line">)
          line.each { |token, value| yield span(token, value.chomp) }
          yield %(</span>)

          line_number += 1
        end

        yield '</pre></div>' if @wrap
      end

      # Code view rows (.blob-code-view, repo.css "Code view"): one row per
      # line holding its number and its code, so hover, selection and the
      # sticky gutter cover the whole line. Each row carries its indentation
      # (--lead, in columns) and the block its indent unit (--code-indent),
      # from which CSS draws VS Code style indent guides.
      def stream_with_line_numbers(tokens)
        rows = []
        token_lines(tokens) do |line|
          text = line.map { |_tok, val| val }.join
          rows << [ line, leading_columns(text), text.strip.empty? ]
        end
        leads = continue_guides_through_blank_lines(rows)

        yield %(<div class="code-lines" style="--code-indent: #{indent_unit(leads)}">)
        rows.each_with_index do |(line, _lead, _blank), index|
          number = @first_line + index
          lead = leads[index]
          style = lead.positive? ? %( style="--lead: #{lead}") : ''
          yield row_start(number, style)
          yield '<span class="code-lc">'
          line.each { |tok, val| yield span(tok, val.chomp) }
          yield '</span></div>'
        end
        yield '</div>'
      end

      # A row's opening tag and its line number
      def row_start(number, style)
        classes = @selected_lines.include?(number) ? 'code-line is-selected' : 'code-line'
        row_id, link_id = %( id="LC#{number}"), %( id="L#{number}") unless @line_url
        href = @line_url ? CGI.escapeHTML(@line_url.call(number)) : "#L#{number}"

        %(<div class="#{classes}"#{row_id}#{style}><a class="code-ln"#{link_id} href="#{href}" data-line="#{number}">#{number}</a>)
      end

      TAB_SIZE = 4

      # Width of the leading whitespace in columns (tabs to the next stop)
      def leading_columns(text)
        columns = 0
        text.each_char do |char|
          case char
          when ' ' then columns += 1
          when "\t" then columns += TAB_SIZE - (columns % TAB_SIZE)
          else break
          end
        end
        columns
      end

      # Blank lines inside a block keep the guides of the code around them,
      # like VS Code: the smaller indentation of the nearest code lines.
      def continue_guides_through_blank_lines(rows)
        leads = rows.map { |_line, lead, blank| blank ? nil : lead }
        previous = Array.new(leads.size)
        last = 0
        leads.each_with_index { |lead, i| last = lead if lead; previous[i] = last }
        following = Array.new(leads.size)
        nxt = 0
        leads.each_index.reverse_each { |i| nxt = leads[i] if leads[i]; following[i] = nxt }
        leads.each_with_index.map { |lead, i| lead || [ previous[i], following[i] ].min }
      end

      # The file's indent step: 4 or 2 when nearly every indented line is a
      # multiple of it, else the tab size
      def indent_unit(leads)
        indented = leads.select(&:positive?)
        return TAB_SIZE if indented.empty?

        [ 4, 2 ].find { |unit| indented.count { |lead| (lead % unit).zero? } >= indented.size * 0.9 } || TAB_SIZE
      end
    end
  end
end
