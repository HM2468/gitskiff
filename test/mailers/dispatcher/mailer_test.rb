# frozen_string_literal: true

require 'test_helper'

module Dispatcher
  class MailerTest < ActionMailer::TestCase
    setup do
      @recipient = User.new(id: 42, username: 'mailer-test', name: 'Mailer Test', email: 'mailer-test@example.com')
    end

    test 'uses the event template when one exists, with both parts' do
      mail = build_mail('ticket.assigned')

      assert_equal %w[text/html text/plain], mail.parts.map(&:mime_type).sort
      assert_includes html(mail), I18n.t('event_bus.email.cta.view_ticket')
      assert_includes text(mail), I18n.t('event_bus.email.cta.view_ticket')
      assert_includes html(mail), ApplicationMailer::SITE_NAME
    end

    test 'falls back to the generic template' do
      mail = build_mail('ticket.state_changed')

      assert_includes html(mail), I18n.t('event_bus.email.view_detail')
    end

    test 'system events use the category template: warning, no CTA, no unsubscribe' do
      mail = build_mail('system.ssh_key_added')

      assert_includes html(mail), ERB::Util.html_escape(I18n.t('event_bus.email.security_notice'))
      assert_not_includes html(mail), I18n.t('event_bus.email.view_detail')
      assert_not_includes html(mail), 'https://example.test/detail'
      assert_nil mail['List-Unsubscribe']
    end

    test 'optional events carry one-click unsubscribe headers' do
      mail = build_mail('ticket.assigned')

      assert_match %r{\A<.+/-/unsubscribe/.+>\z}, mail['List-Unsubscribe'].value
      assert_equal 'List-Unsubscribe=One-Click', mail['List-Unsubscribe-Post'].value
    end

    test 'pull_request.assigned alias renders the review_requested template' do
      mail = build_mail('pull_request.assigned')

      assert_includes html(mail), I18n.t('event_bus.email.cta.review_pr')
    end

    test 'subject is prefixed with the site name' do
      mail = build_mail('ticket.assigned')

      assert_equal "[#{ApplicationMailer::SITE_NAME}] Mail title", mail.subject
      assert_equal [ 'mailer-test@example.com' ], mail.to
    end

    test 'mails of one thread reference the same root id' do
      domain = Settings.gitskiff.host
      first  = build_mail('ticket.assigned', delivery_id: 7, thread: 'ticket-12', list: 'Acme/Web.App')
      second = build_mail('ticket.state_changed', delivery_id: 8, thread: 'ticket-12', list: 'Acme/Web.App')

      assert_equal "notification-7@#{domain}", first.message_id
      assert_equal "notification-8@#{domain}", second.message_id
      [ first, second ].each do |mail|
        assert_equal "<ticket-12@#{domain}>", mail['In-Reply-To'].value
        assert_equal "<ticket-12@#{domain}>", mail['References'].value
        assert_equal "<web-app.acme.#{domain}>", mail['List-Id'].value
      end
    end

    test 'mails without a thread or repo get no references and the shared list id' do
      mail = build_mail('system.ssh_key_added')

      assert_nil mail['In-Reply-To']
      assert_nil mail['References']
      assert_equal "<notifications.#{Settings.gitskiff.host}>", mail['List-Id'].value
    end

    private

    def build_mail(event_key, **thread)
      presentation = { 'title' => 'Mail title', 'body_md' => 'Mail **body**', 'url' => 'https://example.test/detail' }
      Dispatcher::Mailer.with(recipient: @recipient, presentation:, event_key:, **thread).event_notification.tap(&:deliver_now)
    end

    def html(mail) = mail.html_part.body.decoded

    def text(mail) = mail.text_part.body.decoded
  end
end
