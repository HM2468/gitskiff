# frozen_string_literal: true

module Dispatcher
  module Channels
    class Email
      MAILER_METHOD_MAP = {
        'system.ssh_key_added'  => :new_ssh_key_email,
        'note.created'          => :note_new,
        'pull_request.created'  => :pull_request_new,
        'pull_request.merged'   => :pull_request_merge,
        'pull_request.closed'   => :pull_request_close,
        'ticket.created'                         => :ticket_new,
        'ticket.assigned'                        => :ticket_assign,
        'team.member_added'                      => :team_member_notification,
        'team.member_removed'                    => :team_member_notification,
        'team.member_changed'                    => :team_member_notification,
        'team.member_role_changed'               => :team_member_notification,
        'system.namespace_path_changed'          => :namespace_path_was_changed,
        'system.team_destroyed'                  => :team_destroy,
        'system.email_binding'                   => :multi_email,
        'system.access_token_created'            => :access_token_new,
        'system.access_token_regenerated'        => :access_token_regenerate,
        'system.access_token_scopes_changed'     => :access_token_edit,
        'system.team_created'                    => :new_team,
        'system.user_password_reset'             => :reset_password,
        'system.repo_moved'                      => :repo_was_moved
      }.freeze

      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        method_name = MAILER_METHOD_MAP[delivery.notify_event.event_key]
        return unless method_name

        Dispatcher::Mailer.with(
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
