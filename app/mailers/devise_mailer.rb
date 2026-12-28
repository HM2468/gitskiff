# frozen_string_literal: true

# Devise's account mails (config.mailer). Templates stay in views/devise/mailer/.
class DeviseMailer < Devise::Mailer
  layout 'mailer'

  def cancellation_notify(record, opts = {})
    devise_mail(record, :cancellation_notify, opts)
  end
end
