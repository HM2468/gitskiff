# frozen_string_literal: true

# Inbox of the integration mail cases — see docs/testing/integration_test_plan.md §4.
#
# With Sidekiq::Testing.inline! (TestCase setup) and ActionMailer's :test
# delivery (config/environments/test.rb), a request that publishes an event
# delivers synchronously into ActionMailer::Base.deliveries. These helpers
# read that array; TestCase's teardown clears it. No SMTP, no Mailpit, no
# polling. Include into an IntegrationTests::TestCase subclass.
module IntegrationTests
  module MailInbox
    # Every mail delivered to addr (To header, case-insensitive)
    def mails_to(addr)
      ActionMailer::Base.deliveries.select { |mail| Array(mail.to).any? { |a| a.casecmp?(addr) } }
    end

    def last_mail_to(addr)
      mails_to(addr).last
    end

    # The newest mail to addr; optionally its subject must include a string.
    # Returns the Mail::Message for further part / header assertions.
    def assert_mail_delivered(to:, subject_includes: nil)
      found = mails_to(to)
      refute_empty found, lambda {
        "expected a mail delivered to #{to}; subjects so far: " +
          ActionMailer::Base.deliveries.map(&:subject).inspect
      }
      mail = found.last
      if subject_includes
        assert_includes mail.subject, subject_includes,
                        "subject #{mail.subject.inspect} does not include #{subject_includes.inspect}"
      end
      mail
    end
  end
end
