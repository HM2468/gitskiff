# frozen_string_literal: true

# Shared-secret HMAC request signature of the golang components (golang/auth):
# required on every /api/internal/* request (Api::InternalBaseController), and
# on /api/v2 requests the MCP service (golang/mcp) forwards with a user's MCP
# token (Api::BaseController#oauth_token_user).
#
# A request is valid with an HMAC-SHA256 signature (shared secret:
# Settings.gitskiff.internal_token) over method+target+timestamp+nonce+body
# (target = path plus ?query, so query parameters are signed too), a
# timestamp within CLOCK_SKEW and a nonce not seen before (replay guard backed
# by Redis). The wire format is Gitskiff::Auth::InternalSigner.
module InternalSignature
  extend ActiveSupport::Concern

  # How far a request's X-Internal-Timestamp may drift from server time,
  # in either direction, before it is rejected as stale/future.
  CLOCK_SKEW = 5.minutes
  # Nonce replay window: must be >= 2x CLOCK_SKEW so a nonce cannot be
  # forgotten by Redis while its timestamp would still pass the skew check.
  NONCE_TTL = CLOCK_SKEW * 2

  private

  # nil for a correctly signed request, otherwise the rejection reason
  def internal_signature_error
    timestamp = request.headers['X-Internal-Timestamp']
    nonce     = request.headers['X-Internal-Nonce']
    signature = request.headers['X-Internal-Signature']

    return 'Missing signature headers' if [ timestamp, nonce, signature ].any?(&:blank?)
    return 'Timestamp out of range' unless within_clock_skew?(timestamp)
    return 'Nonce already used' unless claim_nonce!(nonce)
    return 'Bad signature' unless valid_signature?(signature, timestamp, nonce)

    nil
  end

  def within_clock_skew?(timestamp)
    ts = Integer(timestamp, 10)
    (Time.now.to_i - ts).abs <= CLOCK_SKEW.to_i
  rescue ArgumentError, TypeError
    false
  end

  # Rejects replayed requests: the first caller to present a given nonce
  # claims it (Rails.cache's unless_exist maps to Redis SET NX under the
  # configured redis_cache_store); any later request with the same nonce
  # is refused. TTL only needs to outlive the clock-skew window a signed
  # timestamp can still pass — after that the signature itself would be
  # rejected anyway.
  def claim_nonce!(nonce)
    Rails.cache.write("internal_api_nonce:#{nonce}", 1, unless_exist: true, expires_in: NONCE_TTL)
  end

  def valid_signature?(signature, timestamp, nonce)
    expected = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token,
      method: request.method, path: request.fullpath, timestamp:, nonce:, body: request.raw_post
    )
    ActiveSupport::SecurityUtils.secure_compare(signature, expected)
  end
end
