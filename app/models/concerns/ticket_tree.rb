# frozen_string_literal: true

module TicketTree
  extend ActiveSupport::Concern

  def descendants
    all_descendants = []
    queue = children.to_a.dup

    until queue.empty?
      child = queue.shift
      all_descendants << child
      queue.concat(child.children)
    end

    all_descendants
  end

  def descendant_ids(child_ids = nil, all_ids = [])
    return [] if id == parent_id

    child_ids = children.pluck(:id) if child_ids.nil?
    if child_ids.present?
      all_ids += child_ids
      child_ids = Ticket.where(parent_id: child_ids).pluck(:id)
      descendant_ids(child_ids, all_ids)
    else
      all_ids
    end
  end

  def descendant_size
    Ticket.where(id: descendant_ids).size
  end

  def has_children?
    children.exists?
  end

  def root_node
    root_id.zero? ? self : root_ticket
  end

  def siblings
    base = if !parent_id.zero?
             Ticket.where(parent_id:)
           elsif !project_id.zero?
             Ticket.where(project_id:, parent_id: 0)
           end
    base = base&.where('id != ?', id) unless new_record?
    base
  end

  def sibling_max_sort
    siblings&.order('sort asc')&.last&.sort.to_i
  end

  def update_descendant_project
    return false unless root_id.zero?

    tree_tickets = Ticket.where(team_id:, root_id: id)
    tree_tickets.update_all(project_id:)
    Ticket.add_operate_log_with(tree_tickets, self)
  end

  def move_subtree(position = {})
    ActiveRecord::Base.transaction do
      tickets = Ticket.where(id: position.values, team_id:).index_by(&:id)
      return errors.add(:base, 'Missing reference ticket for the move operation') if tickets.size != position.size

      parent_ticket = tickets[position[:parent_id].to_i]
      pre_ticket    = tickets[position[:pre_id].to_i]
      next_ticket   = tickets[position[:next_id].to_i]

      sibling_ref = pre_ticket || next_ticket
      if sibling_ref.present?
        if pre_ticket.present? && next_ticket.present? && pre_ticket.parent_id != next_ticket.parent_id
          return errors.add(:base, 'Reference tickets for the move belong to different parents')
        end
        if sibling_ref.parent_id.zero? && sibling_ref.project_id != project_id
          return errors.add(:base, 'Reference tickets for the move belong to a different repo')
        end

        new_parent_id = sibling_ref.parent_id
        new_root_id   = sibling_ref.root_id
        new_depth     = sibling_ref.depth
        pre_sort      = pre_ticket.try(:sort).to_i
        next_sort     = next_ticket.try(:sort).to_i

        interval = pre_ticket.present? ? (pre_sort - next_sort) / 2 : -Ticket::DEFAULT_SORT

        if interval.zero?
          new_sort    = sibling_ref.sort + Ticket::DEFAULT_SORT
          siblings_q  = team.tickets.where(project_id: sibling_ref.project_id, parent_id: sibling_ref.parent_id)
          _pre_siblings = siblings_q.where('sort >= ?', pre_sort).order('sort asc')
        else
          new_sort = sibling_ref.sort - interval
        end
      else
        new_parent_id = parent_ticket.id
        new_root_id   = parent_ticket.root_id.zero? ? parent_ticket.id : parent_ticket.root_id
        new_depth     = parent_ticket.depth + 1
        new_sort      = Ticket::DEFAULT_SORT
      end

      Ticket.where(id:).update_all(parent_id: new_parent_id, root_id: new_root_id, depth: new_depth, sort: new_sort)

      depth_interval  = new_depth - depth
      resolved_root   = new_root_id.zero? ? id : new_root_id
      desc_updates    = {}
      desc_updates[:root_id] = resolved_root if root_id != resolved_root

      if depth != new_depth
        Ticket.where(id: descendant_ids).update_all("\"root_id\" = #{resolved_root}, \"depth\" = \"depth\" + (#{depth_interval})")
      elsif desc_updates.present?
        Ticket.where(id: descendant_ids).update_all(desc_updates)
      end

      self.parent_id = new_parent_id
      add_operate_log_with
    end
  rescue StandardError => e
    Gitskiff::AppLogger.info "#{__method__} error: #{e.message}"
    errors.add(:base, 'Failed to move node')
  end
end
