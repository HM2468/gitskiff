# frozen_string_literal: true

require 'test_helper'

class DeviseMailerTest < ActionMailer::TestCase
  def test_devise_uses_the_application_mailer
    assert_equal DeviseMailer, Devise.mailer
  end

  def test_account_mails_render_from_the_devise_templates_in_the_mailer_layout
    user = User.new(id: 1, email: 'itest-devise@example.com', username: 'itest-devise')

    mail = DeviseMailer.cancellation_notify(user)
    assert_equal [ user.email ], mail.to
    assert_includes mail.body.decoded, 'Your Gitskiff account has been removed.'
    assert_includes mail.body.decoded, '<html'

    reset = DeviseMailer.reset_password_instructions(user, 'itest-token')
    assert_includes reset.body.decoded, 'itest-token'
    assert_includes reset.body.decoded, '<html'
  end
end
