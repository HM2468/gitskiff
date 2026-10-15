# frozen_string_literal: true

module Markdown
  # Links to other sites open in a new tab and pass no ranking or referrer
  module ExternalLinks
    extend self

    REL = 'nofollow noreferrer noopener'

    def call(doc, _context)
      doc.css('a[href]').each do |link|
        host = URI.parse(link['href']).host
        next if host.blank? || own_hosts.include?(host.downcase)

        link['rel'] = REL
        link['target'] = '_blank'
      rescue URI::Error
        next
      end
    end

    private

    def own_hosts
      @own_hosts ||= [ Gitskiff.config.gitskiff.url, *Settings.gitskiff.hosts ].filter_map do |entry|
        (URI.parse(entry.include?('//') ? entry : "//#{entry}").host rescue nil)&.downcase
      end.to_set
    end
  end
end
