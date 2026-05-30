# frozen_string_literal: true

module PullRequestTickets
  extend ActiveSupport::Concern

  def add_relate_ticket(link_ticket, user = updated_by)
    self.stale_related_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    if add_relate_ticket_by_id(link_ticket.id, user)
      touch
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')
    end
  end

  def add_relate_ticket_by_id(link_ticket_id, user = updated_by)
    unless related_ticket_tasks.find_by_targetable_id(link_ticket_id)
      related_ticket_tasks.create(targetable_id: link_ticket_id, operated_id: user.try(:id))
    end
  end

  def remove_relate_ticket(link_ticket, user)
    self.stale_related_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    if (task = related_ticket_tasks.find_by_targetable_id(link_ticket.id))
      task.destroy(user)
      touch
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')
    end
  end

  def need_close_related_tickets?
    !close_related_ticket.zero?
  end

  private

  def sync_related_tickets_from_body
    current_user = updated_by
    old_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(pull_request_info&.body || '')
    new_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(body)

    tickets = if in_team?
      ent = team
      if current_user.in_the_team?(ent)
        ent.tickets.where(ident: new_idents.uniq)
      else
        ent.tickets.with_public.where(tickets: { ident: new_idents.uniq })
      end
              else
      repo.tickets.where(ident: new_idents.uniq)
              end

    new_ids = tickets.pluck(:id)
    old_ids = related_tickets.where(ident: old_idents).pluck(:id)
    add_ids    = new_ids - old_ids
    remove_ids = old_ids - new_ids

    self.stale_related_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    add_ids.each { |id| add_relate_ticket_by_id(id) } if add_ids.present?

    if remove_ids.present?
      related_ticket_tasks.where(targetable_id: remove_ids).each { |task| task.destroy(current_user) }
    end

    if add_ids.present? && !transaction_include_any_action?([ :create ])
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')
    end
  end
end
