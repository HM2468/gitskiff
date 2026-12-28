# frozen_string_literal: true

module Gitskiff
  # Recovers call semantics that Rouge's regex lexers cannot express, so bare
  # method calls render like GitHub's tree-sitter output (purple entities).
  #
  # The engine promotes a generic Name token to Name.Function when the
  # language's rules prove an invocation from the surrounding tokens:
  #
  #   call_follows — the next significant same-line token is a string,
  #                  number, `(`, `{` or the keyword `do`
  #                  (`gem "rails"`, `printf("hi")`)
  #   after        — the identifier directly follows a member/namespace
  #                  operator (`.` in Go/JS/Python/Java, `::` in C++)
  #                  (`fmt.Println`, `std::cout`)
  #
  # Rules are registered per lexer tag in LANGUAGES; add a language by
  # adding an entry (probe with Rouge first — e.g. Rouge's shell lexer
  # emits plain command lines as Text, so it cannot be enhanced here).
  # Tokens keep their original order — the decision simply buffers the
  # identifier and any trailing same-line whitespace until the next
  # significant token arrives.
  module TokenEnhancer
    NAME_FUNCTION = Rouge::Token::Tokens::Name::Function
    NAME          = Rouge::Token::Tokens::Name
    NAME_OTHER    = Rouge::Token::Tokens::Name::Other
    NAME_ATTRIBUTE = Rouge::Token::Tokens::Name::Attribute
    PUNCTUATION   = Rouge::Token::Tokens::Punctuation
    OPERATOR      = Rouge::Token::Tokens::Operator
    KEYWORD       = Rouge::Token::Tokens::Keyword
    TEXT          = Rouge::Token::Tokens::Text

    STRING_RE = %r{\ALiteral\.String(?!\.Interpol)}
    NUMBER_RE = %r{\ALiteral\.Number}

    # What may follow an identifier to prove it is being called.
    FOLLOW_KINDS = {
      string:     ->(tok, _) { tok.qualname.match?(STRING_RE) },
      number:     ->(tok, _) { tok.qualname.match?(NUMBER_RE) },
      open_paren: ->(tok, val) { tok == PUNCTUATION && val == '(' },
      open_brace: ->(tok, val) { tok == PUNCTUATION && val == '{' },
      do_keyword: ->(tok, val) { tok == KEYWORD && val.strip == 'do' }
    }.freeze

    # Per-language rules:
    #   name_tokens    — token types eligible for promotion
    #   lowercase_only — skip capitalized identifiers (Ruby constants/classes)
    #   call_follows   — FOLLOW_KINDS keys proving a call by the next token
    #   after          — member/namespace operator values; promote the
    #                    identifier that directly follows one of them
    LANGUAGES = {
      'ruby' => {
        name_tokens: [ NAME ].freeze,
        lowercase_only: true,
        call_follows: %i[string number open_paren open_brace do_keyword].freeze
      }.freeze,
      'go' => {
        name_tokens: [ NAME ].freeze,
        after: [ '.' ].freeze
      }.freeze,
      'javascript' => {
        name_tokens: [ NAME_OTHER ].freeze,
        after: [ '.' ].freeze
      }.freeze,
      'typescript' => {
        name_tokens: [ NAME_OTHER ].freeze,
        after: [ '.' ].freeze
      }.freeze,
      'python' => {
        name_tokens: [ NAME ].freeze,
        after: [ '.' ].freeze
      }.freeze,
      'c' => {
        name_tokens: [ NAME ].freeze,
        call_follows: %i[open_paren string].freeze
      }.freeze,
      'cpp' => {
        name_tokens: [ NAME ].freeze,
        after: [ '::' ].freeze,
        call_follows: %i[open_paren].freeze
      }.freeze,
      'java' => {
        name_tokens: [ NAME, NAME_ATTRIBUTE ].freeze,
        after: [ '.' ].freeze,
        call_follows: %i[open_paren].freeze
      }.freeze
    }.freeze

    NAME_RE = /\A[A-Za-z_][A-Za-z0-9_]*[?!]?\z/
    CLASS_LIKE_RE = /\A[A-Z]/.freeze

    class << self
      def enhance?(lexer)
        LANGUAGES.key?(tag_of(lexer))
      end

      # Returns the token stream untouched for languages without rules.
      def enhance(tokens, lexer)
        rules = LANGUAGES[tag_of(lexer)]
        return tokens unless rules

        Enumerator.new do |yielder|
          pending = nil   # bare Name awaiting the next significant token
          previous = nil  # significant token pair preceding `pending`
          buffered = []   # same-line whitespace held while deciding

          tokens.each do |tok, val|
            if pending && same_line_space?(tok, val)
              buffered << [ tok, val ]
              next
            end

            if pending
              yielder << if call?(pending, previous, tok, val, rules)
                           [ NAME_FUNCTION, pending[1] ]
                         else
                           pending
                         end
              buffered.each { |pair| yielder << pair }
              buffered.clear
              previous = pending
              pending = nil
            end

            if bare_name?(tok, val, rules)
              pending = [ tok, val ]
            else
              yielder << [ tok, val ]
              previous = [ tok, val ] unless whitespace?(tok, val)
            end
          end

          if pending
            yielder << pending
            buffered.each { |pair| yielder << pair }
          end
        end
      end

      private

      def tag_of(lexer)
        lexer.is_a?(Class) ? lexer.tag : lexer.class.tag
      end

      def bare_name?(tok, val, rules)
        return false unless rules[:name_tokens].include?(tok)
        return false if rules[:lowercase_only] && val.match?(CLASS_LIKE_RE)

        val.match?(NAME_RE)
      end

      def whitespace?(tok, val)
        tok == TEXT && val.strip.empty?
      end

      # Whitespace inside the current line; a newline ends the decision
      # window (a call's opening argument never sits on the next line).
      def same_line_space?(tok, val)
        whitespace?(tok, val) && !val.include?("\n")
      end

      def call?(pending, previous, tok, val, rules)
        after = rules[:after]
        return true if after && previous && member_ref?(previous, after)

        rules[:call_follows]&.any? { |kind| FOLLOW_KINDS[kind].call(tok, val) }
      end

      # The significant token before the pending name is a member access
      # operator (`.` / `::` — lexer-dependent) or a plain operator value.
      def member_ref?(pair, operator_values)
        (pair[0] == OPERATOR || pair[0] == PUNCTUATION) && operator_values.include?(pair[1])
      end
    end
  end
end
