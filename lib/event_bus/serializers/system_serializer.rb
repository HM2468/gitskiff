# frozen_string_literal: true

module EventBus
  module Serializers
    class SystemSerializer < Base
      private

      def build_subject
        case event.event_key
        when 'system.ssh_key_added'
          key = event.subject
          return nil unless key
          { 'type' => 'Key', 'id' => key.id, 'title' => key.try(:title) }

        when 'system.notice'
          nil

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

        else
          nil
        end
      end
    end
  end
end
