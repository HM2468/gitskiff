# frozen_string_literal: true

# Shared defaults for app mailers. Delivery method and SMTP settings are owned by
# the environment config and config/initializers/action_mailer.rb, never set here.
class ApplicationMailer < ActionMailer::Base
  include ApplicationHelper

  helper ApplicationHelper
  helper MarkupHelper

  default_url_options[:host]        = Settings.gitskiff.host
  default_url_options[:protocol]    = Settings.gitskiff.protocol
  default_url_options[:port]        = Settings.gitskiff.port if Settings.gitskiff_on_non_standard_port?
  default_url_options[:script_name] = Settings.gitskiff.relative_url_root

  SITE_NAME = Settings.gitskiff.site_name

  default from: Settings.mailer.from
end
