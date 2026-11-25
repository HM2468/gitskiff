# frozen_string_literal: true

module Seeder
  class DemoTicketData
    USERNAMES = %w[demo-alice demo-bob demo-carol demo-dave].freeze

    def initialize(team)
      @team = team
      @users = User.where(username: USERNAMES).index_by(&:username)
      raise 'Seed Alice, Bob, Carol and Dave first' unless @users.size == USERNAMES.size
    end

    def attributes(title:, phase:, sprint:)
      index = DemoTicketDescriptions::DETAILS.keys.index(title) || raise("Unknown demo ticket: #{title}")
      owner = @users.fetch(USERNAMES[index % USERNAMES.size])
      {
        author: owner, updated_by: owner, assignee_id: owner.id,
        sprint_id: phase == 'not_started' ? nil : sprint&.id, skip_notify: true
      }
    end

    def collaborators_for(title)
      index = DemoTicketDescriptions::DETAILS.keys.index(title) || raise("Unknown demo ticket: #{title}")
      owner = USERNAMES[index % USERNAMES.size]
      random = Random.new(Digest::SHA256.hexdigest(title).to_i(16))
      (USERNAMES - [ owner ]).shuffle(random:).first(random.rand(1..2)).map { |name| @users.fetch(name).id }
    end

    def seed_collaborators(ticket)
      ids = collaborators_for(ticket.title)
      # Seed relationships quietly; model callbacks would generate extra inbox
      # rows and outbound collaborator notifications during demo preparation.
      ticket.ticket_collaborators.where.not(user_id: ids).delete_all
      now = Time.current
      TicketCollaborator.insert_all(ids.map { |id| { ticket_id: ticket.id, user_id: id, created_at: now, updated_at: now } },
                                    unique_by: :uq_ticket_collab_ticket_user)
      ticket.ticket_collaborators.reset
      Rails.cache.delete(CacheKey.ticket_collaborators(ticket.id))
    end

    # Explicit preparation also upgrades an existing demo dataset. Ordinary
    # installation seeds continue to preserve existing ticket descriptions.
    def reconcile!
      sprint = @team.sprints.find_by!(title: 'Demo sprint')
      # Title is backed by ticket_field_values, not a tickets.title column.
      @team.tickets.to_a.select { |ticket| DemoTicketDescriptions::DETAILS.key?(ticket.title) }.each do |ticket|
        attrs = attributes(title: ticket.title, phase: ticket.ticket_state.phase, sprint:)
        Rails.cache.delete_multi(ticket.send(:count_cache_keys))
        ticket.update_columns(author_id: attrs[:author].id, updated_by_id: attrs[:updated_by].id,
                              assignee_id: attrs[:assignee_id], sprint_id: attrs[:sprint_id])
        Rails.cache.delete_multi(ticket.send(:count_cache_keys))
        Rails.cache.delete_multi([ "@ticket_assignee@:#{ticket.id}", "@ticket_milestone@:#{ticket.id}" ])
        seed_collaborators(ticket)
      end
    end
  end
end
