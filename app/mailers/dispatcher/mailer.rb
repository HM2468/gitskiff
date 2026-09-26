# frozen_string_literal: true

module Dispatcher
  class Mailer < ActionMailer::Base
    include ApplicationHelper

    include AbstractController::Callbacks

    helper ApplicationHelper
    helper MarkupHelper
    helper TicketsHelper

    default_url_options[:host]        = Settings.gitskiff.host
    default_url_options[:protocol]    = Settings.gitskiff.protocol
    default_url_options[:port]        = Settings.gitskiff.port if Settings.gitskiff_on_non_standard_port?
    default_url_options[:script_name] = Settings.gitskiff.relative_url_root

    SITE_NAME = Settings.gitskiff.site_name

    default from: Settings.mailer.from

    smtp_cfg = Settings.mailer.smtp.to_h.transform_keys(&:to_sym).compact
    smtp_cfg.delete(:openssl_verify_mode) if smtp_cfg[:openssl_verify_mode] == 'none'
    self.delivery_method = :smtp
    self.smtp_settings   = smtp_cfg

    def event_notification
      @recipient    = params[:recipient]
      @presentation = params[:presentation]
      @event_key    = params[:event_key]
      @title        = @presentation['title']
      @body_md      = @presentation['body_md']
      @url          = @presentation['url']
      mail(to: @recipient.email, subject: "[#{SITE_NAME}] #{@title}")
    end
  end
end
