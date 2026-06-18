# frozen_string_literal: true

module TicketTree
  extend ActiveSupport::Concern

  def descendants
    Ticket.where(id: descendant_ids)
  end

  def descendant_ids
    return [] if id == parent_id

    Ticket.connection.select_values(
      Ticket.sanitize_sql_array([<<~SQL.squish, id])
        WITH RECURSIVE descendants AS (
          SELECT id FROM tickets WHERE parent_id = ?
          UNION ALL
          SELECT t.id FROM tickets t INNER JOIN descendants d ON t.parent_id = d.id
        )
        SELECT id FROM descendants
      SQL
    )
  end

  def descendant_size
    Ticket.where(id: descendant_ids).size
  end

  def children?
    children.exists?
  end

  def root_node
    root_id.zero? ? self : root_ticket
  end

  def siblings
    base = Ticket.where(parent_id:) if !parent_id.zero?
    base = base&.where('id != ?', id) unless new_record?
    base
  end

  def sibling_max_sort
    siblings&.order('sort asc')&.last&.sort.to_i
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
        new_parent_id = sibling_ref.parent_id
        new_root_id   = sibling_ref.root_id
        new_depth     = sibling_ref.depth
        pre_sort      = pre_ticket.try(:sort).to_i
        next_sort     = next_ticket.try(:sort).to_i

        interval = pre_ticket.present? ? (pre_sort - next_sort) / 2 : -Ticket::DEFAULT_SORT

        if interval.zero?
          new_sort    = sibling_ref.sort + Ticket::DEFAULT_SORT
          siblings_q  = team.tickets.where(parent_id: sibling_ref.parent_id)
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
        Ticket.where(id: descendant_ids).update_all(["\"root_id\" = ?, \"depth\" = \"depth\" + (?)", resolved_root, depth_interval])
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
