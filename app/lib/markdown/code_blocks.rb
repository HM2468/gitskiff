# frozen_string_literal: true

require 'cgi'

module Markdown
  # Fenced code blocks are highlighted with Rouge; token classes share the
  # .highlight styles of the code view (repo.css)
  module CodeBlocks
    extend self

    def call(doc, _context)
      doc.css('pre > code').each do |code|
        pre = code.parent
        if pre['lang'].to_s.strip.casecmp?('mermaid')
          pre['class'] = 'markdown-mermaid-source'
          code.content = code.text
          next
        end
        language = pre['lang'].to_s.strip
        tokens = lexer_for(language).lex(code.text.chomp)
        pre.replace(%(<div class="highlight markdown-code-block"><pre data-code-language="#{CGI.escapeHTML(language)}">#{formatter.format(tokens)}</pre></div>))
      end
    end

    # Rouge lexer of a language name: tags and aliases as typed ("c++",
    # "shell-session"), else with "-" / " " as "_", plain text for anything
    # unknown. Shared with shared/code_block (CodeBlockHelper).
    def lexer_for(language)
      name = language.to_s.downcase
      found = Rouge::Lexer.find(name) || Rouge::Lexer.find(name.tr('- ', '__')) if name.present?
      (found || Rouge::Lexers::PlainText).new
    end

    def formatter
      @formatter ||= Rouge::Formatters::HTML.new
    end
  end
end
