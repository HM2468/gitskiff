# frozen_string_literal: true

module Teams
  # Hard-deletes an emptied team: it refuses while the team still holds
  # repositories, tickets or knowledge-base documents, so nobody's work goes
  # with it. What is left is the team's own scaffolding — members, roles,
  # ticket configuration, labels, webhooks, empty sprints, and whatever sits in
  # the ticket / knowledge-base recycle bins — and all of it is deleted for
  # good. There is no restore.
  class DestroyService < Service::Base
    attr_reader :team

    # Remaining resources that block the deletion, as { kind => count }; only
    # kinds with a count above zero are returned
    def self.blockers(team)
      {
        repos:      team.repos.count,
        tickets:    team.tickets.active.count,
        kb_entries: team.wiki_entries.without_deleted.count
      }.select { |_, count| count.positive? }
    end

    def initialize(team, current_user)
      @team         = team
      @current_user = current_user
    end

    def call
      return error(I18n.t('teams.settings.danger.forbidden'), http_status: 403) unless team.danger_zone_allowed?(current_user)
      return error(I18n.t('teams.settings.danger.delete_blocked')) if self.class.blockers(team).any?

      ActiveRecord::Base.transaction do
        team.lock!
        # Re-checked under the lock: a repo or ticket created meanwhile wins
        raise ActiveRecord::Rollback if self.class.blockers(team).any?

        purge_recycle_bins
        purge_members
        purge_ticket_config
        purge_others
        # Frees the path; publishes system.team_destroyed (the owner's email)
        if (namespace = team.namespace)
          namespace.skip_destroy_notification = team.skip_destroy_notification
          namespace.destroy!
        end
        # reload: has_one :namespace (dependent: :nullify) must not touch the destroyed row
        team.reload.destroy!
      end
      return error(I18n.t('teams.settings.danger.delete_blocked')) unless team.destroyed?

      success
    end

    private

    # Recycled tickets go one by one so their field values, comments and
    # refs go with them; children first (higher ids), so a parent's cascade
    # never reaches a ticket without skip_notify. No ticket.deleted events:
    # they were deleted when they went to the bin.
    def purge_recycle_bins
      team.tickets.order(id: :desc).each do |ticket|
        ticket.skip_notify = true
        ticket.destroy!
      end
      # Removes each space's git repo with it (WikiSpace#remove_wiki_repo)
      team.wiki_spaces.find_each(&:destroy!)
      team.wiki_entries.find_each(&:destroy!)
      KnowledgeBase.where(team_id: team.id).delete_all
    end

    # delete_all skips TeamMember's after_destroy: no team.member_removed
    # event per member for a team that is going away
    def purge_members
      team.wiki_entry_permissions.delete_all
      team.all_team_members.delete_all
    end

    # The team's copies of the system presets refuse destroy (guard_system)
    # and teams.ticket_state_set_id holds a foreign key, so: point the team at
    # the global presets, then delete in foreign-key order
    def purge_ticket_config
      global_priority_set = TicketPrioritySet.find_by!(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil)
      team.update_columns(ticket_state_set_id: TicketAttributes::STATE_KANBAN, ticket_priority_set_id: global_priority_set.id)

      type_ids         = TicketType.where(team_id: team.id).ids
      state_set_ids    = TicketStateSet.where(team_id: team.id).ids
      priority_set_ids = TicketPrioritySet.where(team_id: team.id).ids
      TeamTemplate.where(team_id: team.id).delete_all
      TicketField.where(ticket_field_set_id: type_ids).delete_all
      TicketType.where(id: type_ids).delete_all
      TicketState.where(ticket_state_set_id: state_set_ids).delete_all
      TicketStateSet.where(id: state_set_ids).delete_all
      TicketPriority.where(ticket_priority_set_id: priority_set_ids).delete_all
      TicketPrioritySet.where(id: priority_set_ids).delete_all
      team.ticket_views.destroy_all
      TicketViewSetting.where(team_id: team.id).delete_all
    end

    # Rows without a dependent on Team; the rest (roles, sprints, events,
    # attachments, webhooks, notification config) go with team.destroy!
    def purge_others
      team.labels.destroy_all
      team.oauth_applications.destroy_all
    end
  end
end
