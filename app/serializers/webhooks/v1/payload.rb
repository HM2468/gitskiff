# frozen_string_literal: true

module Webhooks
  module V1
    # Builds the v1 webhook body from a delivery's internal payload. The internal
    # payload (Presenters, inbox, snapshots) is free to change; this envelope is
    # the public contract documented in docs/api/webhooks.md.
    class Payload
      VERSION = '1'

      # subject['type'] => [object_type, projection]
      OBJECT_TYPES = {
        'Ticket'      => %w[ticket ticket],
        'PullRequest' => %w[pull_request pull_request],
        'Comment'     => %w[comment comment],
        'Push'        => %w[push push],
        'Release'     => %w[release release],
        'Sprint'      => %w[sprint sprint]
      }.freeze

      # Internal metadata keys exposed under "details", renamed for receivers
      DETAIL_KEYS = {
        'target_user_id'  => 'user_id',
        'collaborator_id' => 'user_id',
        'attach_file_id'  => 'file_id',
        'file_name'       => 'file_name'
      }.freeze

      def self.build(payload, delivery_id:)
        new(payload, delivery_id:).call
      end

      def initialize(payload, delivery_id:)
        @payload     = payload.to_h.except('presentation').deep_stringify_keys
        @delivery_id = delivery_id
      end

      def call
        subject  = @payload['subject'].presence || {}
        metadata = @payload['metadata'].to_h
        object_type, projection = OBJECT_TYPES[subject['type']]

        {
          'event'       => @payload['event'],
          'action'      => @payload['event'].to_s.split('.', 2).last,
          'event_id'    => @payload['event_id'],
          'delivery_id' => @delivery_id,
          'occurred_at' => @payload['occurred_at'],
          'test'        => metadata['test'] == true,
          'sender'      => Entities.user(@payload['actor']),
          'team'        => Entities.team(@payload['team']),
          'repository'  => Entities.repository(subject['repo']),
          'object_type' => object_type,
          'object'      => projection && Entities.public_send(projection, subject),
          'changes'     => metadata['changes'].to_h,
          'details'     => details(metadata)
        }
      end

      private

      def details(metadata)
        DETAIL_KEYS.each_with_object({}) do |(from, to), h|
          h[to] = metadata[from] if metadata.key?(from)
        end
      end
    end
  end
end
