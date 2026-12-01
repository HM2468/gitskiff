# frozen_string_literal: true

module PullRequestTickets
  extend ActiveSupport::Concern

  module ClassMethods
    # Tickets a user may link from a pull request of a repository: the active
    # tickets bound to it (tickets.repo_id), team and personal repositories
    # alike — a team ticket must be bound to the repository before it can be
    # linked. One rule covers every entry point (sidebar dropdown, body
    # mentions, commit messages): whoever may read the repository's tickets
    # sees all of them. Team members go through their team role; everyone
    # else through the repository's read permission, which a public
    # repository grants to anyone.
    def linkable_tickets_for(repo, user = nil)
      scope = repo.issues.active
      return scope if repo.visibility_public?
      return Ticket.none if user.blank?

      team = repo.team
      if team.is_a?(Team) && (user.super_admin? || (user.team_member(team).try(:active?) && !user.blocked?))
        return TeamPolicy::Scope.new(user, team).resolve_repo_issues(repo)
      end

      RepoPolicy.new(user, repo).read_ticket? ? scope : Ticket.none
    end
  end

  def add_relate_ticket(link_ticket, user = updated_by)
    if add_relate_ticket_by_id(link_ticket.id, user)
      touch
      EventBus.publish('pull_request.ticket_updated', actor: updated_by, subject: self, team:)
    end
  end

  def add_relate_ticket_by_id(link_ticket_id, user = updated_by)
    unless related_ticket_links.find_by(target_id: link_ticket_id)
      related_ticket_links.create(target_id: link_ticket_id, author_id: user.try(:id))
    end
  end

  def remove_relate_ticket(link_ticket, user)
    if (link = related_ticket_links.find_by(target_id: link_ticket.id))
      link.destroy(user)
      touch
      EventBus.publish('pull_request.ticket_updated', actor: updated_by, subject: self, team:)
    end
  end

  def need_close_related_tickets?
    close_related_ticket?
  end

  def linkable_tickets(user = nil)
    self.class.linkable_tickets_for(repo, user)
  end

  # The linked tickets a viewer may read, in the order the views list them:
  # open tickets (not_started / progressing) before the finished ones
  # (resolved / rejected), each group by ident. Tickets in the recycle bin
  # are left out, and so is a ticket the viewer cannot read — the PR
  # sidebar and the API detail both list only these, so a private ticket's
  # title never leaks. Callers preload what their view needs.
  def readable_related_tickets(user)
    return [] if user.blank?

    related_tickets.reject(&:in_recycle_bin?)
                   .select { |ticket| user.can?(:read, ticket) }
                   .sort_by { |ticket| [ TicketAttributes::FINISHED_PHASES.include?(ticket.phase) ? 1 : 0, ticket.ident.to_s ] }
  end

  # Replaces the ticket links the user can see with the given ticket ids
  # (full sync: linked tickets missing from the set are unlinked — one that
  # moved to another repository included, since the user still sees it).
  # Only tickets the user may link are added; links out of their reach — a
  # private ticket — stay as they are.
  def sync_related_tickets(ticket_ids, user = updated_by)
    given      = ticket_ids.map(&:to_i).uniq
    current    = related_ticket_ids
    # The links as they are now, not as an earlier load (or sync) saw them
    related_tickets.reset
    manageable = readable_related_tickets(user).map(&:id)
    addable    = linkable_tickets(user).where(id: given).pluck(:id)
    wanted     = (current - manageable) | (given & (manageable | addable))
    return false if wanted.sort == current.sort

    (current - wanted).each { |id| remove_relate_ticket_by_id(id, user) }
    (wanted - current).each { |id| add_relate_ticket_by_id(id, user) }
    touch
    EventBus.publish('pull_request.ticket_updated', actor: user, subject: self, team:)
    true
  end

  # Target ticket ids of the links, read from the table. `related_ticket_links
  # .pluck` answers the in-memory list once the association was loaded in this
  # request (readable_related_tickets loads it), which misses links changed
  # since — and a loaded association is never refreshed by preloading, so
  # callers that read the links after a sync reset the associations first.
  def related_ticket_ids
    related_ticket_links.scope.pluck(:target_id)
  end

  def remove_relate_ticket_by_id(ticket_id, user = updated_by)
    if (link = related_ticket_links.find_by(target_id: ticket_id))
      link.destroy(user)
    end
  end

  private

  def sync_related_tickets_from_body
    current_user = updated_by
    old_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(pr_info&.body.to_s)
    new_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(body.to_s)

    # A link made from the sidebar is not mentioned in the old body, so it
    # never lands in old_ids and survives a body edit; only links the old
    # body mentioned and the new one no longer does are removed.
    new_ids = linkable_tickets(current_user).where_idents(new_idents.uniq).pluck(:id)
    old_ids = related_tickets.where_idents(old_idents).pluck(:id)
    add_ids    = new_ids - old_ids
    remove_ids = old_ids - new_ids

    add_ids.each { |id| add_relate_ticket_by_id(id) } if add_ids.present?

    if remove_ids.present?
      related_ticket_links.where(target_id: remove_ids).each { |link| link.destroy(current_user) }
    end

    if add_ids.present? && !transaction_include_any_action?([ :create ])
      EventBus.publish('pull_request.ticket_updated', actor: updated_by, subject: self, team:)
    end
  end
end
