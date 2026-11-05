# frozen_string_literal: true

# Redirect URI policy shared by first-party application management (profile
# OAuth applications page) and RFC 7591 dynamic registration
# (OauthRegistrationsController): every URI must be https, plain http on a
# loopback host (local agents / CLIs), or a private-use native app scheme
# (RFC 8252 7.1) outside FORBIDDEN_SCHEMES. The column stores the list
# newline-joined (Doorkeeper splits on whitespace); Doorkeeper's own
# redirect-URI validation still runs alongside this one.
class OauthRedirectUriValidator < ActiveModel::EachValidator
  MAX_REDIRECT_URIS = 10
  MAX_URI_LENGTH    = 2000
  # Private-use schemes of native apps (RFC 8252 7.1) are fine; these are not
  FORBIDDEN_SCHEMES = %w[javascript data file vbscript about blob].freeze

  class << self
    # A single raw URI string (not the joined column value)
    def acceptable?(raw)
      return false if raw.size > MAX_URI_LENGTH || raw.match?(/\s/)

      uri = URI.parse(raw)
      return false if uri.scheme.blank? || uri.fragment

      case uri.scheme.downcase
      when 'https' then uri.host.present?
      when 'http'  then OauthApplication::LOOPBACK_HOSTS.include?(uri.host)
      else !FORBIDDEN_SCHEMES.include?(uri.scheme.downcase)
      end
    rescue URI::InvalidURIError
      false
    end
  end

  def validate_each(record, attribute, value)
    uris = value.to_s.split(/\r?\n|\s+/).map(&:strip).reject(&:blank?).uniq
    record.errors.add(attribute, :blank) if uris.empty?
    record.errors.add(attribute, :too_many, count: MAX_REDIRECT_URIS) if uris.size > MAX_REDIRECT_URIS
    record.errors.add(attribute, :invalid_redirect_uri) if uris.any? { |uri| !self.class.acceptable?(uri) }
  end
end
