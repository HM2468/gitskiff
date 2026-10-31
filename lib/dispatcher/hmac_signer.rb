# frozen_string_literal: true

module Dispatcher
  # HMAC header values of outbound webhooks, shared by WebHook (hmac auth) and
  # the CI/CD trigger webhook. config holds WebHook::HMAC_DEFAULTS keys:
  # sign_template is rendered with {body} plus vars and signed;
  # value_template is rendered with {signature} plus vars.
  module HmacSigner
    module_function

    def header_value(secret, config, body:, vars: {})
      message = render(config['sign_template'], vars.merge('body' => body))
      raw = OpenSSL::HMAC.digest(config['algorithm'].upcase, secret, message)
      signature = config['encoding'] == 'base64' ? Base64.strict_encode64(raw) : raw.unpack1('H*')
      render(config['value_template'], vars.merge('signature' => signature))
    end

    # Single pass so values substituted in are never re-expanded
    def render(template, vars)
      template.to_s.gsub(/\{(\w+)\}/) { vars.fetch(Regexp.last_match(1), Regexp.last_match(0)) }
    end
  end
end
