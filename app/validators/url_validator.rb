# encoding: utf-8

#
# example:
#  class WebHook < ActiveRecord::Base
#    validates url, url: { format: URI.regexp, allow_forbidden_host: true, allow_internal: true }
#  end

class UrlValidator < ActiveModel::EachValidator
  DEFAULT_OPTIONS = {
    format: URI.regexp(%w[http https]),
    allow_forbidden_host: Rails.env.development?,
    allow_internal: false,
    allow_skip_host_prefixes: []
  }.freeze

  def initialize(options = {})
    options = DEFAULT_OPTIONS.merge(options)
    super(options)
  end

  def validate_each(record, attribute, value)
    if options[:allow_skip_host_prefixes].any? { |prefix| value.start_with?(prefix) }
      return
    end
    if options[:format] && value !~ options[:format]
      record.errors.add(attribute, :invalid_format)
    elsif !options[:allow_forbidden_host] && forbidden_host?(value)
      record.errors.add(attribute, :is_forbidden_host)
    end
  end

  private

  def forbidden_host?(url)
    Gitskiff::UrlBlocker.blocked_url?(
      url,
      schemes: [ 'http', 'https' ],
      allow_localhost: false,
      allow_local_network: false,
      allow_internal: options[:allow_internal])
  end
end
