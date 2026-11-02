# frozen_string_literal: true

# Base for /api/v1/hooks/*: inbound webhooks from external systems a team
# configured. Each controller authenticates with its own credential (never a
# PAT, OAuth token, session or the internal HMAC) and answers 404 for an
# unknown, disabled or unauthenticated target without telling them apart.
# Errors use the shared API error body (Api::ErrorRendering).
class Api::V1::Hooks::BaseController < Api::V1::BaseController
  include Api::ErrorRendering

  MAX_BODY = 64.kilobytes

  # Hooks read and validate the raw body themselves; wrapping would parse it
  # first and turn invalid JSON into a 500
  wrap_parameters false

  rescue_from StandardError, with: :internal_error
  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  private

  # The raw body, read at most MAX_BODY + 1 bytes; nil after answering 413
  def raw_body
    return @raw_body if defined?(@raw_body)

    body = request.body.read(MAX_BODY + 1).to_s
    request.body.rewind
    @raw_body = if body.bytesize > MAX_BODY
                  render_error("Request body exceeds #{MAX_BODY / 1.kilobyte} KB", :content_too_large)
                  nil
                else
                  body
                end
  end

  def bearer_token
    request.headers['Authorization'].to_s[/\ABearer (\S+)\z/i, 1]
  end
end
