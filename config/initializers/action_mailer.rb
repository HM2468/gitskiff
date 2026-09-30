# frozen_string_literal: true

# Single source of SMTP settings (gitskiff settings.yml `mailer.smtp`, ENV driven).
# Each environment still picks its own delivery_method (letter_opener / :test / :smtp).
Rails.application.config.after_initialize do
  smtp = Settings.mailer.smtp.to_h.transform_keys(&:to_sym).compact
  smtp.delete(:openssl_verify_mode) if smtp[:openssl_verify_mode] == 'none'
  smtp.delete(:authentication) if smtp[:authentication] == 'none'
  ActionMailer::Base.smtp_settings = smtp
end
