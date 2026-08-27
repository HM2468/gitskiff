# frozen_string_literal: true

module TicketTree
  extend ActiveSupport::Concern

  # Raised by #ancestor_ids when parent_id points at a ticket that no
  # longer exists (e.g. hard-deleted) — the chain can't be resolved.
  class MissingAncestorError < StandardError; end

  # Returns all descendant tickets as an AR relation.
  def descendants
    Ticket.where(id: descendant_ids)
  end

  # Returns descendant ids via a single recursive CTE.
  # Unsaved records have no descendants (and no id to query by).
  def descendant_ids
    return [] unless persisted?

    Ticket.connection.select_values(<<~SQL.squish)
      WITH RECURSIVE cte AS (
        SELECT id FROM tickets WHERE parent_id = #{id} AND id != #{id}
        UNION ALL
        SELECT t.id FROM tickets t JOIN cte ON t.parent_id = cte.id
      )
      SELECT id FROM cte
    SQL
  end

  # Returns ancestor ids from immediate parent up to the root,
  # closest-parent-first. Walks one level at a time (rather than a single
  # recursive CTE) so a broken chain — parent_id pointing at a ticket that
  # no longer exists — raises instead of silently coming back empty, which
  # would be indistinguishable from "this is a top-level ticket".
  def ancestor_ids
    ids = []
    current_parent_id = parent_id.to_i
    seen = Set.new

    while current_parent_id.nonzero?
      raise MissingAncestorError, "ticket #{current_parent_id} not found" if seen.include?(current_parent_id)
      seen << current_parent_id

      parent_id_value = Ticket.where(id: current_parent_id).pick(:parent_id)
      raise MissingAncestorError, "ticket #{current_parent_id} not found" if parent_id_value.nil?

      ids << current_parent_id
      current_parent_id = parent_id_value.to_i
    end

    ids
  end

  # Counts descendants without loading them into Ruby.
  def descendant_size
    return 0 unless persisted?

    Ticket.connection.select_value(<<~SQL.squish).to_i
      WITH RECURSIVE cte AS (
        SELECT id FROM tickets WHERE parent_id = #{id} AND id != #{id}
        UNION ALL
        SELECT t.id FROM tickets t JOIN cte ON t.parent_id = cte.id
      )
      SELECT COUNT(*) FROM cte
    SQL
  end

  def children?
    children.exists?
  end

  def root_node
    root_id.zero? ? self : root_ticket
  end

  # Returns siblings (other tickets with the same parent).
  # Returns nil when this ticket has no parent (root-level).
  def siblings
    return nil if parent_id.to_i.zero?

    base = Ticket.where(parent_id:)
    new_record? ? base : base.where.not(id:)
  end

  # Max sort value among siblings; uses PG MAX aggregate instead of order+last.
  def sibling_max_sort
    siblings&.maximum(:sort).to_i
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

        if pre_ticket.present? && next_ticket.present?
          # Insert between two siblings: bisect the sort gap.
          gap = (next_ticket.sort - pre_ticket.sort) / 2
          new_sort = gap.zero? ? pre_ticket.sort + Ticket::DEFAULT_SORT : pre_ticket.sort + gap
        elsif pre_ticket.present?
          new_sort = pre_ticket.sort + Ticket::DEFAULT_SORT
        else
          # Insert before next_ticket.
          new_sort = next_ticket.sort - Ticket::DEFAULT_SORT
        end
      else
        new_parent_id = parent_ticket.id
        new_root_id   = parent_ticket.root_id.zero? ? parent_ticket.id : parent_ticket.root_id
        new_depth     = parent_ticket.depth + 1
        new_sort      = Ticket::DEFAULT_SORT
      end

      Ticket.where(id:).update_all(
        parent_id: new_parent_id,
        root_id:   new_root_id,
        depth:     new_depth,
        sort:      new_sort
      )

      depth_delta   = new_depth - depth
      resolved_root = new_root_id.zero? ? id : new_root_id
      root_changed  = root_id != resolved_root
      depth_changed = depth_delta.nonzero?

      if depth_changed || root_changed
        # Update the entire subtree in a single PG statement via CTE.
        Ticket.connection.execute(<<~SQL.squish)
          WITH RECURSIVE cte AS (
            SELECT id FROM tickets WHERE parent_id = #{id} AND id != #{id}
            UNION ALL
            SELECT t.id FROM tickets t JOIN cte ON t.parent_id = cte.id
          )
          UPDATE tickets
             SET root_id = #{resolved_root},
                 depth   = tickets.depth + (#{depth_delta})
           WHERE tickets.id IN (SELECT id FROM cte)
        SQL
      end

      self.parent_id = new_parent_id
      add_operate_log_with
    end
  rescue StandardError => e
    Gitskiff::AppLogger.info "#{__method__} error: #{e.message}"
    errors.add(:base, 'Failed to move node')
  end
end
