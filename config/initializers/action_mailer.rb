# frozen_string_literal: true

# Single source of SMTP settings (gitskiff settings.yml `mailer.smtp`, ENV driven).
# Each environment still picks its own delivery_method (:smtp to Mailpit in dev / :test / :smtp).
Rails.application.config.after_initialize do
  smtp = Settings.mailer.smtp.to_h.transform_keys(&:to_sym).compact
  smtp.delete(:openssl_verify_mode) if smtp[:openssl_verify_mode] == 'none'
  # No auth: drop credentials too, otherwise Net::SMTP attempts AUTH and relays like Mailpit reject it
  smtp.except!(:authentication, :user_name, :password) if smtp[:authentication].to_s == 'none'
  ActionMailer::Base.smtp_settings = smtp
end
