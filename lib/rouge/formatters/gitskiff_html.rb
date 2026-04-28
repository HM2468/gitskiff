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
      # Content will be wrapped in a div with the given
      # `:css_class` unless `:wrap` is set to "false".
      def initialize(opts = {})
        @css_class = opts.fetch(:css_class, 'highlight markdown-code-block')
        @language = opts.fetch(:language, '')
        @line_numbers = opts.fetch(:line_numbers, false)
        @wrap = opts.fetch(:wrap, true)
      end

      def setFilename(filename)
        @link_tag = filename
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

        yield '</pre><div class="markdown-code-block-copy-btn"></div></div>' if @wrap
      end

      def stream_with_line_numbers(tokens)
        num_lines = 0
        formatted = +''
        numbers = +''

        token_lines(tokens) do |line|
          formatted_line = +''
          num_lines += 1
          line.each do |tok, val|
            formatted_line << span(tok, val)
          end
          formatted_line << "\n"

          if @link_tag.present?
            numbers_link = "<a href='#L#{@link_tag}#{num_lines}' class='L#{@link_tag}#{num_lines}'>#{num_lines}</a>\n"
          else
            numbers_link = "<a href='#L#{num_lines}' id='L#{num_lines}'>#{num_lines}</a>\n"
          end
          numbers << numbers_link
          formatted << "<div class='line' id='LC#{num_lines}'>#{formatted_line}</div>"
        end

        yield "<div class=#{@css_class.inspect}>" if @wrap
        yield "<div class='line-numbers'>"
        yield numbers
        yield '</div>'

        yield %Q(<div class="highlight markdown-code-block"><pre class="#{@language}">)
        yield formatted
        yield '</pre><div class="markdown-code-block-copy-btn"></div></div>'
        yield '</div>' if @wrap
      end
    end
  end
end
