# frozen_string_literal: true

module PullRequestTickets
  extend ActiveSupport::Concern

  def add_relate_ticket(link_ticket, user = updated_by)
    self.stale_related_ticket_ids = related_ticket_links.pluck(:target_id)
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
    self.stale_related_ticket_ids = related_ticket_links.pluck(:target_id)
    if (link = related_ticket_links.find_by(target_id: link_ticket.id))
      link.destroy(user)
      touch
      EventBus.publish('pull_request.ticket_updated', actor: updated_by, subject: self, team:)
    end
  end

  def need_close_related_tickets?
    close_related_ticket?
  end

  private

  def sync_related_tickets_from_body
    current_user = updated_by
    old_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(pr_info&.body.to_s)
    new_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(body.to_s)

    tickets = if team_scoped?
      ent = team
      if current_user.in_the_team?(ent)
        ent.tickets.where(ident: new_idents.uniq)
      else
        ent.tickets.with_public.where(tickets: { ident: new_idents.uniq })
      end
              else
      repo.issues.where(ident: new_idents.uniq)
              end

    new_ids = tickets.pluck(:id)
    old_ids = related_tickets.where(ident: old_idents).pluck(:id)
    add_ids    = new_ids - old_ids
    remove_ids = old_ids - new_ids

    self.stale_related_ticket_ids = related_ticket_links.pluck(:target_id)
    add_ids.each { |id| add_relate_ticket_by_id(id) } if add_ids.present?

    if remove_ids.present?
      related_ticket_links.where(target_id: remove_ids).each { |link| link.destroy(current_user) }
    end

    if add_ids.present? && !transaction_include_any_action?([ :create ])
      EventBus.publish('pull_request.ticket_updated', actor: updated_by, subject: self, team:)
    end
  end
end
