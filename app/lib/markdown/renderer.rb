# frozen_string_literal: true

# Server-side Markdown rendering.
#
# Every entry point runs the same flow:
#
#   Commonmarker → Nokogiri fragment → steps (each mutates the fragment) → Sanitizer
#
# The Sanitizer is always the last step, so nothing a step writes can bypass it;
# steps never need to escape or re-check their own output.
#
# Context keys (all optional):
#   repo, ref, path, blob - repository file being viewed: relative links resolve
#                            against them (path is the file for blob: true, else the
#                            directory)
#   team, current_user    - reference lookup and member nicknames
#   keep_username         - single_line: @mentions keep the typed name
#   cache_key             - cache the result under this key
module Markdown
  module Renderer
    extend self

    CACHE_NAMESPACE = 'markdown/v5'

    COMMONMARKER_OPTIONS = {
      render:    { unsafe: true, hardbreaks: false, escaped_char_spans: false, github_pre_lang: true },
      extension: { strikethrough: true, tagfilter: true, table: true, autolink: true, tasklist: true,
                   footnotes: true, header_ids: '' }
    }.freeze
    # Documents reflow soft-wrapped source; comments preserve typed line breaks.
    # Comments share one page: no heading ids, they would collide across comments.
    # Escaped characters get a span of their own, so "\@name" is no mention:
    # the "@" and the name end up in different text nodes.
    NOTE_OPTIONS = COMMONMARKER_OPTIONS.merge(
      render: COMMONMARKER_OPTIONS[:render].merge(hardbreaks: true, escaped_char_spans: true),
      extension: COMMONMARKER_OPTIONS[:extension].merge(header_ids: nil)
    ).freeze
    # Code blocks are highlighted by Markdown::CodeBlocks with Rouge, not Commonmarker
    COMMONMARKER_PLUGINS = { syntax_highlighter: nil }.freeze

    DOCUMENT_STEPS = [ CodeBlocks, Media, RepoLinks, ExternalLinks ].freeze
    NOTE_STEPS     = [ CodeBlocks, Media, References, ExternalLinks ].freeze
    LINE_STEPS     = [ Autolink, References, ExternalLinks ].freeze

    # Repository files and READMEs: front matter shown as a table, relative links
    # resolved against context repo / ref / path
    def file(text, context = {})
      cached(context[:cache_key]) do
        text = normalize(text)
        front_matter, text = FrontMatter.extract(text)
        render(text, context, DOCUMENT_STEPS, prefix: front_matter)
      end
    end

    # Wiki and knowledge-base pages, descriptions
    def document(text, context = {})
      cached(context[:cache_key]) { render(normalize(text), context, DOCUMENT_STEPS) }
    end

    # Comments: references (@user, #ticket, !pull request, commit:sha) become links
    def note(text, context = {})
      cached(context[:cache_key]) { render(normalize(text), context, NOTE_STEPS, options: NOTE_OPTIONS) }
    end

    # Commit messages: plain text, escaped; only URLs and references become links
    def single_line(text, context = {})
      doc = Nokogiri::HTML5.fragment('')
      doc.add_child(Nokogiri::XML::Text.new(normalize(text), doc.document))
      run(doc, context, LINE_STEPS)
    end

    # The parsed comment before any step runs, for readers of its prose
    # (Mentions::Parser). Never sanitized: not for output.
    def note_fragment(text)
      Nokogiri::HTML5.fragment(Commonmarker.to_html(normalize(text), options: NOTE_OPTIONS, plugins: COMMONMARKER_PLUGINS))
    end

    private

    def render(text, context, steps, options: COMMONMARKER_OPTIONS, prefix: nil)
      html = Commonmarker.to_html(text, options:, plugins: COMMONMARKER_PLUGINS)
      run(Nokogiri::HTML5.fragment("#{prefix}#{html}"), context, steps)
    end

    def run(doc, context, steps)
      steps.each { |step| step.call(doc, context) }
      Sanitizer.call(doc)
    end

    # UTF-8 (git blobs arrive as binary) and LF line endings
    def normalize(text)
      text = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
      text.include?("\r\n") ? text : text.tr("\r", "\n")
    end

    def cached(key, &)
      key.present? ? Rails.cache.fetch([ CACHE_NAMESPACE, *Array(key) ], &) : yield
    end
  end
end
