# frozen_string_literal: true

module Markdown
  # Last step of every render: an allowlist of elements, attributes, URL
  # protocols and CSS classes. Raw HTML in the Markdown source and everything
  # the steps generated go through it alike.
  module Sanitizer
    extend self

    HEADINGS = %w[h1 h2 h3 h4 h5 h6].freeze

    # Only classes the renderer itself emits, Rouge token classes included; any
    # other class (e.g. a Tailwind utility in raw HTML) could restyle the page
    # around the content
    CLASSES = Set.new(%w[
      anchor footnote-ref footnotes footnote-backref
      gfm gfm-user gfm-ticket gfm-pull_request gfm-commit
      highlight markdown-code-block markdown-mermaid-source gitskiff-md-video gitskiff-md-audio
    ]).tap { |set| Rouge::Token.each_token { |token| set << token.shortname if token.shortname.present? } }.freeze

    # Footnote ids; headings may carry any id
    FOOTNOTE_ID = /\Afn(?:ref)?-[\w-]+\z/

    MEDIA_PROTOCOLS = { 'src' => [ 'http', 'https', :relative ] }.freeze

    CLASS_FILTER = lambda do |env|
      node = env[:node]
      return unless node.element? && node['class']

      kept = node['class'].split.select { |name| CLASSES.include?(name) }
      kept.empty? ? node.remove_attribute('class') : node['class'] = kept.join(' ')
    end

    ID_FILTER = lambda do |env|
      node = env[:node]
      return unless node.element? && node['id'] && !HEADINGS.include?(env[:node_name])

      node.remove_attribute('id') unless FOOTNOTE_ID.match?(node['id'])
    end

    # Only read-only task-list checkboxes survive
    INPUT_FILTER = lambda do |env|
      node = env[:node]
      return unless env[:node_name] == 'input'
      return node.unlink unless node['type'] == 'checkbox'

      node['disabled'] = ''
    end

    CONFIG = {
      elements: HEADINGS + %w[
        p br hr div span section blockquote pre code kbd samp var tt
        b i strong em del ins s strike sup sub small mark abbr cite dfn q bdo time wbr ruby rt rp
        ol ul li dl dt dd table thead tbody tfoot tr td th caption
        a img video audio details summary figure figcaption input
      ],
      attributes: {
        all:          %w[class title lang dir align aria-hidden aria-label],
        'a'          => %w[href id rel target data-username data-footnote-ref data-footnote-backref],
        'img'        => %w[src alt width height],
        'video'      => %w[src controls],
        'audio'      => %w[src controls],
        'li'         => %w[id],
        'ol'         => %w[start type],
        'td'         => %w[colspan rowspan],
        'th'         => %w[colspan rowspan],
        'section'    => %w[data-footnotes],
        'input'      => %w[type checked disabled],
        'details'    => %w[open],
        'time'       => %w[datetime],
        'blockquote' => %w[cite],
        'q'          => %w[cite],
        'del'        => %w[cite],
        'ins'        => %w[cite]
      }.merge(HEADINGS.index_with { %w[id] }),
      protocols: {
        'a'          => { 'href' => [ 'http', 'https', 'mailto', :relative ] },
        # data: images are inert in <img> and common in pasted content
        'img'        => { 'src' => [ 'http', 'https', 'data', :relative ] },
        'video'      => MEDIA_PROTOCOLS,
        'audio'      => MEDIA_PROTOCOLS,
        'blockquote' => { 'cite' => [ 'http', 'https', :relative ] },
        'q'          => { 'cite' => [ 'http', 'https', :relative ] },
        'del'        => { 'cite' => [ 'http', 'https', :relative ] },
        'ins'        => { 'cite' => [ 'http', 'https', :relative ] }
      },
      remove_contents: %w[script style],
      transformers:    [ INPUT_FILTER, CLASS_FILTER, ID_FILTER ]
    }.freeze

    def call(doc)
      promote_heading_ids(doc)
      Sanitize.fragment(doc.to_html, CONFIG)
    end

    private

    # Commonmarker puts a heading's id on its anchor link; the id belongs on the
    # heading, so links to #id scroll to it and no <a> needs an arbitrary id
    def promote_heading_ids(doc)
      doc.css(HEADINGS.map { |h| "#{h} > a.anchor[id]" }.join(', ')).each do |anchor|
        anchor.parent['id'] = anchor.remove_attribute('id').value
      end
    end
  end
end
