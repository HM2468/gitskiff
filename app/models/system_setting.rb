# frozen_string_literal: true

# Instance-wide settings edited in the admin panel and applied without a
# restart. One row per SystemSetting::Registry section: an optional switch
# (enabled), plain config (value jsonb) and secrets (encrypted JSON). A
# section without a row, or a field without a stored value, falls back to its
# config/settings.yml default.
#
# Reads go through a Redis cache shared by every Puma / Sidekiq process and
# cleared on commit, so a saved change applies to the next request or job.
# Secrets are never cached: they are decrypted from the row on use.
class SystemSetting < ActiveRecord::Base
  CACHE_KEY = 'system_settings/v2'
  # Safety net for rows changed outside ActiveRecord (raw SQL, psql)
  CACHE_TTL = 5.minutes

  belongs_to :updated_by, class_name: 'User', optional: true

  serialize :secrets, coder: JSON
  encrypts :secrets

  validate :validate_section

  after_commit :clear_cache

  # Request / job scoped memo of the cached rows
  class Current < ActiveSupport::CurrentAttributes
    attribute :rows
  end

  class << self
    def enabled?(key)
      section = Registry.fetch(key)
      stored = rows.dig(section.key.to_s, 'enabled')
      stored.nil? ? section.default_enabled? : stored
    end

    def get(key, field_name)
      section = Registry.fetch(key)
      field = section.fields.fetch(field_name.to_sym)
      stored = field.secret ? find_by(key: section.key.to_s)&.secrets&.dig(field.name.to_s) : rows.dig(section.key.to_s, 'value', field.name.to_s)
      stored.nil? ? field.default_value : stored
    end

    def customized?(key) = rows.key?(Registry.fetch(key).key.to_s)

    # Current SMTP settings, nil while the mail section has no row (the boot
    # time settings from config/initializers/action_mailer.rb then apply)
    def smtp_settings
      record = find_by(key: 'mail')
      record && smtp_settings_from(record.effective_values)
    end

    # ActionMailer smtp_settings from mail section values (string keys)
    def smtp_settings_from(values)
      smtp = {
        address:              values['address'],
        port:                 values['port'],
        domain:               values['domain'],
        user_name:            values['user_name'],
        password:             values['password'],
        authentication:       values['authentication'],
        enable_starttls_auto: values['enable_starttls_auto'],
        tls:                  values['tls'],
        openssl_verify_mode:  values['openssl_verify_mode']
      }.compact
      # No auth: drop credentials too, otherwise Net::SMTP attempts AUTH and relays like Mailpit reject it
      smtp.except!(:authentication, :user_name, :password) if smtp[:authentication].to_s == 'none'
      smtp
    end

    def reset_cache
      Current.rows = nil
      Rails.cache.delete(CACHE_KEY)
    end

    private

    def rows
      Current.rows ||= Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) do
        where(key: Registry.keys).pluck(:key, :enabled, :value)
                                 .to_h { |key, enabled, value| [ key, { 'enabled' => enabled, 'value' => value || {} } ] }
      end
    end
  end

  def section = Registry.find(key)

  def effective_enabled?
    enabled.nil? ? section.default_enabled? : enabled
  end

  # Stored value of a field, or its default
  def field_value(field)
    stored = field.secret ? secrets&.dig(field.name.to_s) : value&.dig(field.name.to_s)
    stored.nil? ? field.default_value : stored
  end

  def secret_stored?(field) = secrets&.dig(field.name.to_s).present?

  def effective_values
    section.fields.values.to_h { |field| [ field.name.to_s, field_value(field) ] }
  end

  # Applies a submitted admin form. A blank plain field falls back to its
  # default; a blank secret keeps the stored one.
  def assign_form(params, user)
    self.enabled = ActiveModel::Type::Boolean.new.cast(params[:enabled]) if section.toggle
    self.value = section.plain_fields.to_h { |field| [ field.name.to_s, field.cast(params[field.name]) ] }.compact
    kept = (secrets || {}).slice(*section.secret_fields.map { |field| field.name.to_s })
    section.secret_fields.each do |field|
      submitted = field.cast(params[field.name])
      kept[field.name.to_s] = submitted unless submitted.nil?
    end
    self.secrets = kept.presence
    self.updated_by = user
  end

  # Field errors are added on registry field names, which are not columns.
  # Secrets never reach an error message.
  def read_attribute_for_validation(name)
    field = section&.fields&.[](name.to_sym)
    return super unless field

    field.secret ? nil : field_value(field)
  end

  private

  def validate_section
    return errors.add(:key, :inclusion) unless section

    section.fields.each_value do |field|
      type, options = field.error_for(field_value(field))
      errors.add(field.name, type, **(options || {})) if type
    end
  end

  def clear_cache = self.class.reset_cache
end
