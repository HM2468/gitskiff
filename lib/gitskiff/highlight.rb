# frozen_string_literal: true

module Gitskiff
  class Highlight
    TIMEOUT_BACKGROUND = 30.seconds
    TIMEOUT_FOREGROUND = 3.seconds
    MAXIMUM_TEXT_HIGHLIGHT_SIZE = 256.kilobytes
    # Bump to invalidate cached rendered blobs (see Repos::BlobService#render_code)
    CACHE_VERSION = 5

    def self.highlight(blob_name, blob_content, content: nil, language: nil, line_numbers: true, plain: false)
      new(blob_name, blob_content, language:, line_numbers:)
        .highlight(content || blob_content, continue: false, plain:)
    end

    attr_reader :blob_name

    def initialize(blob_name, blob_content, language: nil, line_numbers: true, **formatter_options)
      @formatter = Rouge::Formatters::GitskiffHTML.new(line_numbers:, wrap: false, **formatter_options)
      @language = language
      @blob_name = blob_name
      @blob_content = blob_content
    end

    def highlight(text, continue: true, plain: false)
      plain ||= text.length > MAXIMUM_TEXT_HIGHLIGHT_SIZE

      highlight_text(text, continue:, plain:)
    end

    def lexer
      @lexer ||= custom_language || begin
        Rouge::Lexer.guess(filename: @blob_name, source: @blob_content).new
      rescue Rouge::Guesser::Ambiguous => e
        e.alternatives.min_by(&:tag)
      end
    end

    private

    CUSTOM_LANGUAGE_HASH = {
      '.wxss' => 'css',
      '.wxml' => 'html',
      '.svelte' => 'html'
    }

    def custom_language
      @language ||= CUSTOM_LANGUAGE_HASH[File.extname(@blob_name).downcase]
      Rouge::Lexer.find_fancy(@language) if @language
    end

    def highlight_text(text, continue: true, plain: false)
      if plain
        highlight_plain(text)
      else
        highlight_rich(text, continue:)
      end
    end

    def highlight_plain(text)
      @formatter.format(Rouge::Lexers::PlainText.lex(text)).html_safe
    end

    def highlight_rich(text, continue: true)
      tokens = lexer.lex(text, continue:)
      tokens = TokenEnhancer.enhance(tokens, lexer)
      Timeout.timeout(timeout_time) { @formatter.format(tokens).html_safe }
    rescue
      highlight_plain(text)
    end

    def timeout_time
      Gitskiff::Runtime.sidekiq? ? TIMEOUT_BACKGROUND : TIMEOUT_FOREGROUND
    end
  end
end
