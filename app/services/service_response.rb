# frozen_string_literal: true

class ServiceResponse
  # ---------- factory methods ----------

  def self.success(message: nil, payload: {}, http_status: 200)
    new(status: :success, message:, payload:, http_status:)
  end

  def self.error(message:, payload: {}, http_status: nil, error_type: nil)
    new(status: :error, message:, payload:, http_status:, error_type:)
  end

  def self.pending(message:, payload: {}, http_status: nil)
    new(status: :pending, message:, payload:, http_status:)
  end

  # Wrap a block; converts Service::Error subclasses to error responses.
  # Any other exception re-raises so it surfaces as a 500.
  #
  # Usage:
  #   def call
  #     ServiceResponse.wrap do
  #       raise Service::ValidationError, '...' unless valid?
  #       success(payload: { record: obj })
  #     end
  #   end
  def self.wrap(&block)
    result = yield
    return result if result.is_a?(ServiceResponse)
    # Bare return value (e.g. success shorthand) gets wrapped as a success payload.
    success(payload: result)
  rescue Service::Error => e
    error(message: e.message, http_status: e.http_status, error_type: e.error_type)
  end

  # Backward-compatible block form used in older services during migration.
  # Prefer ServiceResponse.wrap for new code.
  def self.rescue_response(error_klass_map = {})
    response = new(status: :success, message: nil, payload: {}, http_status: 200)
    yield(response) if block_given?
    response
  rescue Service::Error => e
    error(message: e.message, http_status: e.http_status, error_type: e.error_type)
  rescue Exception => e # rubocop:disable Lint/RescueException
    http_status = error_klass_map[e.class.to_s].presence || 500
    raise e if Rails.env.development? && error_klass_map[e.class.to_s].blank?
    error(message: e.message, payload: {}, http_status:)
  end

  # ---------- instance ----------

  attr_accessor :status, :message, :http_status, :payload, :error_type

  def initialize(status:, message: nil, payload: {}, http_status: nil, error_type: nil)
    self.status     = status
    self.message    = message
    self.payload    = payload
    self.http_status = http_status
    self.error_type  = error_type
  end

  def success? = status.to_sym == :success
  def error?   = status.to_sym == :error
  def pending? = status.to_sym == :pending

  # Hash-style access kept for backward compatibility during migration.
  def [](key)
    return nil unless %w[status message http_status payload].include?(key.to_s)
    send(key)
  rescue StandardError
    nil
  end
end
