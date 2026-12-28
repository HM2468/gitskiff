# frozen_string_literal: true

# Instance-wide settings edited in the admin panel and applied without a
# restart. One row per SystemSetting::Registry section (db/seeds/004_system_settings.rb); its value jsonb holds
# the section's config keys, including the "enabled" switch of a toggle section. Keys ending in _secret are
# stored encrypted (ActiveRecord Encryption) and decrypted on use. A missing
# row, an empty value ({}) or a key without a stored value falls back to its
# config/settings.yml default (which reads .env).
#
# Reads go through a Redis cache shared by every Puma / Sidekiq process and
# cleared on commit, so a saved change applies to the next request or job.
# Secrets stay encrypted in the cache.
# == Schema Information
#
# Table name: system_settings
#
#  id         :bigint(8)        not null, primary key
#  key        :string(64)       not null
#  value      :jsonb            not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
# Indexes
#
#  index_system_settings_on_key  (key) UNIQUE
#
class SystemSetting < ActiveRecord::Base
  CACHE_KEY = 'system_settings/v3'
  # Safety net for rows changed outside ActiveRecord (raw SQL, psql)
  CACHE_TTL = 5.minutes
  ENABLED = 'enabled'
  # Shown in place of a stored secret; submitting it back keeps the secret
  SECRET_MASK = '******'

  validate :validate_section

  after_commit :clear_cache

  # Request / job scoped memo of the cached rows
  class Current < ActiveSupport::CurrentAttributes
    attribute :rows
  end

  class << self
    def enabled?(key)
      section = Registry.fetch(key)
      section.toggle && get(section.key, :enabled) == true
    end

    def get(key, field_name)
      section = Registry.fetch(key)
      read_field(section.fields.fetch(field_name.to_sym), rows[section.key.to_s])
    end

    def customized?(key) = rows[Registry.fetch(key).key.to_s].present?

    # Current SMTP settings, nil while the mail section stores nothing (the
    # boot time settings from config/initializers/action_mailer.rb then apply)
    def smtp_settings
      stored = rows['mail']
      return if stored.blank?

      smtp_settings_from(Registry.fetch(:mail).fields.values.to_h { |f| [ f.name.to_s, read_field(f, stored) ] })
    end

    # ActionMailer smtp_settings from decrypted mail section values (string keys)
    def smtp_settings_from(values)
      smtp = {
        address:              values['address'],
        port:                 values['port'],
        domain:               values['domain'],
        user_name:            values['user_name'],
        password:             values['password_secret'],
        authentication:       values['authentication'],
        enable_starttls_auto: values['enable_starttls_auto'],
        tls:                  values['tls'],
        openssl_verify_mode:  values['openssl_verify_mode']
      }.compact
      # No auth: drop credentials too, otherwise Net::SMTP attempts AUTH and relays like Mailpit reject it
      smtp.except!(:authentication, :user_name, :password) if smtp[:authentication].to_s == 'none'
      smtp
    end

    # Stored value of a field (decrypted when secret), or its default
    def read_field(field, stored)
      raw = stored&.dig(field.name.to_s)
      return field.default_value if raw.nil?

      field.secret? ? encryptor.decrypt(raw) : raw
    end

    def encryptor = ActiveRecord::Encryption.encryptor

    def reset_cache
      Current.rows = nil
      Rails.cache.delete(CACHE_KEY)
    end

    private

    def rows
      Current.rows ||= Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) do
        where(key: Registry.keys).pluck(:key, :value).to_h
      end
    end
  end

  def section = Registry.find(key)

  def customized? = value.present?

  # Every field with its effective value, secrets decrypted
  def effective_values
    section.fields.values.to_h { |field| [ field.name.to_s, self.class.read_field(field, value) ] }
  end

  # Text for the admin config box: what the admin submitted, or every
  # effective value as pretty JSON with secrets masked. Saving it back stores
  # only the values that differ from their default (see #parse_config).
  def config_json
    return @config_text if @config_text

    JSON.pretty_generate(section.fields.values.to_h { |field| [ field.name.to_s, display_value(field) ] })
  end

  # The field has a value saved in this row (not its settings.yml default)
  def saved?(field) = value.to_h.key?(field.name.to_s)

  # Effective value for display, a present secret masked
  def display_value(field)
    current = self.class.read_field(field, value)
    field.secret? ? (SECRET_MASK if current.present?) : current
  end

  # Applies a submitted admin form: the config JSON when given, and a bare
  # enabled switch (the sign-up switch on the user list). A key left out or
  # blank falls back to its default; a secret left masked keeps the stored one.
  def assign_form(params)
    @config_errors = []
    next_value = (value || {}).dup
    next_value.merge!(parse_config(params[:config])) if params.key?(:config)
    next_value[ENABLED] = ActiveModel::Type::Boolean.new.cast(params[:enabled]) if section.toggle && params.key?(:enabled)
    self.value = next_value.compact
  end

  private

  # Config JSON to stored values: plain keys cast, secrets encrypted. A value
  # equal to its settings.yml default is not stored, so the row keeps only
  # what the admin changed and the default keeps following settings.yml.
  def parse_config(text)
    @config_text = text.to_s
    submitted = JSON.parse(@config_text.presence || '{}')
    return config_error(:not_an_object) || {} unless submitted.is_a?(Hash)

    (submitted.keys - section.fields.keys.map(&:to_s)).each { |name| config_error(:unknown_key, field: name) }
    section.fields.values.to_h do |field|
      raw = submitted[field.name.to_s]
      next [ field.name.to_s, secret_value(field, raw) ] if field.secret?

      cast = field.cast(raw)
      [ field.name.to_s, (cast unless cast == field.default_value) ]
    end
  rescue JSON::ParserError => e
    config_error(:invalid_json, detail: e.message.truncate(200))
    {}
  end

  # Encrypted value for a submitted secret. Encryption is non-deterministic,
  # so an unchanged secret (left masked, or resubmitted as the same plain
  # text) keeps its stored ciphertext and only a changed one is re-encrypted.
  def secret_value(field, raw)
    stored = value&.dig(field.name.to_s)
    return stored if raw == SECRET_MASK

    plain = field.cast(raw)
    return plain unless plain.is_a?(String)
    return if plain == field.default_value
    return stored if stored && self.class.encryptor.decrypt(stored) == plain

    self.class.encryptor.encrypt(plain)
  end

  def config_error(type, **options)
    @config_errors << [ type, options ]
    nil
  end

  def validate_section
    return errors.add(:key, :inclusion) unless section

    @config_errors&.each { |type, options| errors.add(:value, type, **options) }
    section.fields.each_value do |field|
      # A secret is checked as stored: its ciphertext is a string like the plain text
      current = field.secret? ? value&.dig(field.name.to_s) : self.class.read_field(field, value)
      type, options = field.error_for(current)
      next unless type

      errors.add(:value, :invalid_field, field: field.name, detail: errors.generate_message(:value, type, options || {}))
    end
  end

  def clear_cache = self.class.reset_cache
end
