# frozen_string_literal: true

class ServiceResponse
  def self.success(message: nil, payload: {}, http_status: 200)
    new(status: :success, message:, payload:, http_status:)
  end

  def self.error(message:, payload: {}, http_status: nil, error_type: nil)
    new(status: :error, message:, payload:, http_status:, error_type:)
  end

  def self.pending(message:, payload: {}, http_status: nil)
    new(status: :pending, message:, payload:, http_status:)
  end

  def self.rescue_response(error_klass_map = {}, &block)
    begin
      response = new(status: :success, message: nil, payload: {}, http_status: 200)
      yield(response) if block_given?
      response
    rescue Exception => e
      http_status = error_klass_map[e.class.to_s].presence || 500
      raise e if Rails.env.development? && error_klass_map[e.class.to_s].blank?
      error(message: e.message, payload: {}, http_status:)
    end
  end

  attr_accessor :status, :message, :http_status, :payload, :error_type

  def initialize(status:, message: nil, payload: {}, http_status: nil, error_type: nil)
    self.status = status
    self.message = message
    self.payload = payload
    self.http_status = http_status
    self.error_type = error_type
  end

  def success?
    status.to_sym == :success
  end

  def error?
    status.to_sym == :error
  end

  def pending?
    status.to_sym == :pending
  end

  def [](key)
    return nil unless %W[status message http_status payload].include?(key.to_s)
    send(key) rescue nil
  end

  private
end
