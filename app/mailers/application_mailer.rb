# frozen_string_literal: true

# Shared defaults for app mailers. Delivery method and SMTP settings are owned by
# the environment config and config/initializers/action_mailer.rb, never set here.
class ApplicationMailer < ActionMailer::Base
  include ApplicationHelper

  helper ApplicationHelper
  helper MarkupHelper

  default_url_options[:host]        = Settings.gitskiff.host
  default_url_options[:protocol]    = Settings.gitskiff.protocol
  default_url_options[:port]        = Settings.gitskiff.port if Settings.gitskiff.non_standard_port
  default_url_options[:script_name] = Settings.gitskiff.relative_url_root

  # Both read at send time, so admin panel changes (SystemSetting) apply at once
  default from: -> { SystemSetting.get(:mail, :from) }

  def self.site_name = SystemSetting.get(:general, :site_name)
end
