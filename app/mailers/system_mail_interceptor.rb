# frozen_string_literal: true

# Applies the admin panel mail settings (SystemSetting section :mail) to every
# outgoing message right before delivery, app mailers and Devise::Mailer alike,
# so SMTP changes take effect without a restart. Registered in
# config/initializers/action_mailer.rb.
class SystemMailInterceptor
  def self.delivering_email(message)
    # Test / file delivery in dev and test environments stays untouched
    return unless ActionMailer::Base.delivery_method == :smtp

    unless SystemSetting.enabled?(:mail)
      message.perform_deliveries = false
      Rails.logger.info("[mail] delivery disabled by system setting, dropped: #{message.subject}")
      return
    end

    smtp = SystemSetting.smtp_settings
    message.delivery_method(:smtp, smtp) if smtp
  end
end
