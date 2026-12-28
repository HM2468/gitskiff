# frozen_string_literal: true

module EventBus
  module Serializers
    class SystemSerializer < Base
      include Entities::Base

      private

      def build_subject
        case event.event_key
        when 'system.ssh_key_added'
          key = event.subject
          return nil unless key
          { 'type' => 'Key', 'id' => key.id, 'title' => key.try(:title) }

        when 'system.team_created', 'system.team_destroyed'
          nil

        when 'system.namespace_path_changed'
          namespace = Namespace.find_by(id: event.metadata['namespace_id'])
          return nil unless namespace
          {
            'type'         => 'Namespace',
            'id'           => namespace.id,
            'namespace_id' => namespace.id
          }

        when 'system.repo_moved'
          nil

        when 'system.email_binding'
          email = Email.unscoped.find_by(id: event.metadata['email_id'])
          return nil unless email

          subject = { 'type' => 'Email', 'id' => email.id, 'email' => email.email }
          # The confirmation link only goes to the address being bound
          if event.metadata['action'] == 'binding_email' && email.confirmation_token.present?
            subject['url'] = login_account_confirm_url(confirmation_token: email.confirmation_token)
          end
          subject

        else
          nil
        end
      end
    end
  end
end
