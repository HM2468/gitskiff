# frozen_string_literal: true

module Dispatcher
  module Channels
    class Email
      MAILER_METHOD_MAP = {
        "system.ssh_key_added"          => :new_ssh_key_email,
        "note.created"                  => :note_new,
        "pull_request.created"          => :pull_request_new,
        "pull_request.assigned"         => :pull_request_assigned,
        "pull_request.review_requested" => :pull_request_review_requested,
        "pull_request.merged"           => :pull_request_merged,
        "pull_request.closed"           => :pull_request_closed,
        "ticket.created"                => :ticket_new,
        "ticket.assigned"               => :ticket_assigned
      }.freeze

      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        method_name = MAILER_METHOD_MAP[delivery.notify_event.event_key]
        return unless method_name

        NotifyMailer.with(
          recipient: delivery.recipient,
          event:     delivery.notify_event,
          payload:   delivery.payload
        ).public_send(method_name).deliver_now
      rescue NotImplementedError
        # Mailer method not yet implemented; skip silently
      end

      private

      attr_reader :delivery
    end
  end
end
