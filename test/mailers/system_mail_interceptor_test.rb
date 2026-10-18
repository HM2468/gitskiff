# frozen_string_literal: true

require 'test_helper'

class SystemMailInterceptorTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup    { reset }
  teardown { reset }

  test 'leaves non-SMTP delivery untouched' do
    message = build_message
    SystemSetting.create!(key: 'mail', value: { 'enabled' => false })

    SystemMailInterceptor.delivering_email(message)

    assert message.perform_deliveries
  end

  test 'drops every mail while mail is switched off' do
    SystemSetting.create!(key: 'mail', value: { 'enabled' => false })
    message = build_message

    smtp_delivery { SystemMailInterceptor.delivering_email(message) }

    assert_not message.perform_deliveries
  end

  test 'injects the saved SMTP settings' do
    SystemSetting.create!(key: 'mail', value: { 'enabled' => true, 'address' => 'smtp.example.com', 'port' => 2525 })
    message = build_message

    smtp_delivery { SystemMailInterceptor.delivering_email(message) }

    assert message.perform_deliveries
    assert_equal 'smtp.example.com', message.delivery_method.settings[:address]
    assert_equal 2525, message.delivery_method.settings[:port]
  end

  private

  def build_message = Mail.new(to: 'someone@example.com', subject: 'hi', body: 'hi')

  def smtp_delivery
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :smtp
    yield
  ensure
    ActionMailer::Base.delivery_method = original
  end

  def reset
    SystemSetting.delete_all
    SystemSetting.reset_cache
  end
end
