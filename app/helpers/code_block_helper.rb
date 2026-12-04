# frozen_string_literal: true

module CodeBlockHelper
  # The highlighted body of shared/code_block for a language (`lang:`): Rouge
  # tokens with the Markdown code blocks' lexer lookup, colored by the
  # .highlight rules (repo.css) on the block's dark --syn-* palette
  # (modules/shared.css). Rouge escapes the text; unknown languages stay
  # plain.
  def highlighted_code(code, lang)
    tokens = Markdown::CodeBlocks.lexer_for(lang).lex(code.to_s.chomp)
    Markdown::CodeBlocks.formatter.format(tokens).html_safe # rubocop:disable Rails/OutputSafety
  end
end
