# encoding: UTF-8

module Gitskiff
  String = ::String

  String.class_eval do
    # emoji unicode tables: https://apps.timwhitlock.info/emoji/tables/unicode

    def strip_emoji
      text = encode('UTF-8', invalid: :replace, undef: :replace) # new, unfrozen copy

      [
        /[\u{1f300}-\u{1f5ff}]/, # symbols & pictographs
        /[\u{25FF}-\u{2BEF}]/,   # enclosed chars
        /[\u{1f600}-\u{1f64f}]/, # emoticons
        /[\u{2702}-\u{27b0}]/,   # dingbats
        /[\u{1f680}-\u{1f6c0}]/, # transport
        /[\u{1f910}-\u{1f981}]/, # faces
        /[\u{1f170}-\u{1f251}]/  # enclosed alphanumerics
      ].each { |re| text = text.gsub(re, '') }

      text
    end

    # Strip Markdown to plain text.
    # options:
    #   link: true (default) — keep link text; false — remove link text too
    #   image_link: false (default) — remove image URLs
    def strip_markdown(options = {})
      opts = { link: true, image_link: false }.merge(options)
      html = Commonmarker.to_html(self, options: %i[UNSAFE], extensions: %i[table strikethrough autolink])
      doc = Nokogiri::HTML.fragment(html)
      doc.search('a').each do |node|
        opts[:link] ? node.replace(node.text) : node.remove
      end
      doc.search('img').each do |node|
        node.replace(opts[:image_link] ? node['src'].to_s : node['alt'].to_s)
      end
      doc.text.strip
    end

    def remove_html_and_markdown
      Nokogiri::HTML.fragment(self).text.try(:strip_markdown, link: false)
    end

    def strip_4bytes
      self.each_char.select { |c| c.bytes.count < 4 }.join('')
    end

    def encode_uri_component
      URI.escape(self, Regexp.new("[^#{URI::PATTERN::UNRESERVED}]"))
    end

    def is_crud_empty?
      trim_str = ''
      return true if self.match(/\<|\>/)
      self.codepoints.to_a.each do |codepoint|
        next if codepoint <= 32
        chr = codepoint.chr
        next if chr.match(/\'|\.|\,|\:|\;|\"|\\/)
        trim_str << chr
      end
      trim_str.length == 0
    rescue
      false
    end
  end
end
