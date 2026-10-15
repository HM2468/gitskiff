# frozen_string_literal: true

module Markdown
  # An image whose source is a video or audio file (![demo](demo.mp4)) becomes
  # a player, with a link to the file as fallback content
  module Media
    extend self

    EXTENSIONS = {
      'video' => %w[mp4 m4v ogv webm mpg mpeg],
      'audio' => %w[aac m4a mp3 oga ogg wav]
    }.freeze

    def call(doc, _context)
      doc.css('img[src]').each do |img|
        type = media_type(img['src'])
        img.replace(player(doc, img, type)) if type && img.ancestors('a').empty?
      end
    end

    private

    def media_type(src)
      ext = File.extname(src.split(/[?#]/).first.to_s).delete_prefix('.').downcase
      EXTENSIONS.find { |_type, exts| exts.include?(ext) }&.first
    end

    def player(doc, img, type)
      label = (img['title'] || img['alt']).presence || File.basename(img['src'].split(/[?#]/).first.to_s)
      node = doc.document.create_element(type, src: img['src'], controls: '', title: label,
                                               class: "gitskiff-md-#{type}")
      node.add_child(doc.document.create_element('a', label, href: img['src']))
      node
    end
  end
end
