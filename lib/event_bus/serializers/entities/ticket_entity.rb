# frozen_string_literal: true

module EventBus
  module Serializers
    module Entities
      module TicketEntity
        extend self
        include Base

        def build(ticket)
          return nil unless ticket
          {
            type:          'Ticket',
            id:            ticket.id,
            ident:         ticket.ident,
            title:         ticket.title,
            state:         ticket.ticket_state&.phase,
            state_name:    ticket.ticket_state&.display_title,
            type_name:     ticket.ticket_field_set&.display_name,
            author:        UserEntity.build(ticket.author),
            assignee:      ticket.assignee ? UserEntity.build(ticket.assignee, team: ticket.team) : nil,
            collaborators: ticket.collaborators.map { |u| UserEntity.build(u) },
            labels:        ticket.labels.map { |l| LabelEntity.build(l) },
            repo:          ticket.repo ? RepoEntity.build(ticket.repo) : nil,
            url:           ticket_url(ticket),
            body:          ticket.description,
            created_at:    ticket.created_at&.iso8601,
            updated_at:    ticket.updated_at&.iso8601
          }
        end

        private

        def ticket_url(ticket)
          return nil unless ticket.in_repo?
          repo_ticket_url(ticket.repo, ticket)
        rescue
          nil
        end
      end
    end
  end
end
