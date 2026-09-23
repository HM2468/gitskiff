module Tickets
  class TreeService
    class TicketTreeError < StandardError; end

    def initialize(root_node)
      raise TicketTreeError.new('root_node is type error, class of root_node must be Ticket') unless root_node.is_a?(::Ticket)
      @root_node = root_node
      @all_nodes = ([ @root_node ] + ::Ticket.where(root_id: @root_node.id).to_a).index_by(&:id)
      @change_root_nodes = {}
      @change_parent_nodes = {}
      @change_depth_nodes = {}
      @change_sort_nodes = []
      @transfer_node_ids = []
      @not_transfer_node_ids = []
      @max_sort_parent_map = {}
      @new_root_parogram_map = []
      @new_team = nil
    end

    def transfer_out_team(ids, new_team = nil)
      return if ids.blank?
      raise TicketTreeError.new('params type error, params must be an Array') unless ids.is_a?(Array)
      @new_team = new_team
      @transfer_node_ids = ids.map(&:to_i)
      @transfer_node_ids.each { |id| @all_nodes[id].instance_variable_set(:@is_transfer_out, true) }

      @not_transfer_node_ids = ::Ticket.where(root_id: @root_node.id).where('id not in (?)', @transfer_node_ids)
        .order('depth asc').order('parent_id asc').order('sort asc').pluck(:id)
      @max_sort_parent_map = ::Ticket.where(root_id: @root_node.id).select('MAX(sort) AS max_sort, parent_id').group(:parent_id).index_by(&:parent_id)

      if @new_team.present?
        @all_nodes.each do |id, ticket|
          ticket.instance_variable_set(:@left_parent_id, ticket.parent_id)
          ticket.instance_variable_set(:@left_root_id, ticket.root_id)
          ticket.instance_variable_set(:@left_depth, ticket.depth)
        end
      end

      befor_save
      save_changes
    end

    def descendants(ticket)
      return ::Ticket.where(root_id: @root_node.id) if ticket.id == @root_node.id

      ids = descendant_ids(ticket)
      ::Ticket.where(id: ids)
    end

    private
    def descendant_ids(ticket, ids = [])
      children_ids = @all_nodes.map { |key, value| value.id if value.parent_id == ticket.id }.compact

      return ids if children_ids.blank?

      ids += children_ids
      children_ids.each do |id|
        descendant_ids(@all_nodes[id], ids)
      end
    end

    def save_changes
      ActiveRecord::Base.transaction do
        if @change_root_nodes.present?
          @change_root_nodes.each do |key, ids|
            ::Ticket.where(id: ids).update_all({ root_id: key })
          end
        end

        if @change_parent_nodes.present?
          @change_parent_nodes.each do |key, ids|
            tickets = ::Ticket.where(id: ids)
            add_operate_log(tickets, { parent_id: key })
            tickets.update_all({ parent_id: key })
          end
        end

        if @change_depth_nodes.present?
          @change_depth_nodes.each do |key, ids|
            ::Ticket.where(id: ids).update_all({ depth: key })
          end
        end

        if @change_sort_nodes.present?
          change_sort_nodes = @all_nodes.select { |key, node| key.in?(@change_sort_nodes.uniq) }.values
          change_sort_nodes.each { | node | node.update_column(:sort, node.sort) }
        end

        if @new_team.blank?
          tickets = ::Ticket.where(id: @transfer_node_ids)
          add_operate_log(tickets, { parent_id: 0 })
          tickets.update_all(root_id: 0, parent_id: 0, sort: 0, depth: 0)
        end
      end
    end

    def add_operate_log(tickets, changed_map = {})
      changed_map.each do |key, value|
        tickets.each { |ticket| ticket[key] = value }
      end
      ::Ticket.add_operate_log_with(tickets)
    end

    def befor_save
      @not_transfer_node_ids.each do |id|
        node = @all_nodes[id]
        edit_node(node)
      end

      if @new_team.present?
        @transfer_node_ids.each do |id|
          node = @all_nodes[id]
          edit_tansfer_node(node)
        end
      end

      return if @new_root_parogram_map.blank?
      @new_root_parogram_map.each { |node| update_info({ sort: 0 }, node) }
    end

    def edit_tansfer_node(node)
      new_parent = new_transfer_parent(node)
      if new_parent.present?
        parent_id = new_parent.id
        root_id = new_parent.instance_variable_get(:@left_parent_id).zero? ? new_parent.id : new_parent.instance_variable_get(:@left_root_id)
        depth = new_parent.instance_variable_get(:@left_depth) + 1
        edit_params = { parent_id:, root_id:, depth: }

        if new_parent.id != node.instance_variable_get(:@left_parent_id)
          sort = @max_sort_parent_map[new_parent.id].max_sort + ::Ticket::DEFAULT_SORT
          @max_sort_parent_map[new_parent.id].max_sort = sort
          edit_params[:sort] = sort
        end
        update_transfer_info(edit_params, node)
      else
        update_transfer_info({ parent_id: 0, root_id: 0, depth: 0 }, node)
      end
    end

    def edit_node(node)
      new_parent = new_parent(node)
      if new_parent.present?
        parent_id = new_parent.id
        root_id = new_parent.root_id.zero? ? new_parent.id : new_parent.root_id
        depth = new_parent.depth + 1
        edit_params = { parent_id:, root_id:, depth: }
        if new_parent.id != node.parent_id
          sort = @max_sort_parent_map[new_parent.id].max_sort + ::Ticket::DEFAULT_SORT
          @max_sort_parent_map[new_parent.id].max_sort = sort
          edit_params[:sort] = sort
        end
        update_info(edit_params, node)
      else
        update_info({ parent_id: 0, root_id: 0, depth: 0 }, node)
        @new_root_parogram_map << node
      end
    end

    def new_transfer_parent(node)
      parent = @all_nodes[node.instance_variable_get(:@left_parent_id)]
      return nil if parent.blank?

      if parent.instance_variable_get(:@is_transfer_out)
        parent
      else
        new_transfer_parent(parent)
      end
    end

    def new_parent(node)
      parent = @all_nodes[node.parent_id]
      return nil if parent.blank?
      if parent.instance_variable_get(:@is_transfer_out)
        new_parent(parent)
      else
        parent
      end
    end

    def update_info(opts = {}, node)
      opts.each do |key, value|
        next if node[key] == value
        node[key] = value

        case key.to_sym
        when :depth
          @change_depth_nodes[value] ||= []
          @change_depth_nodes[value].push(node.id)
        when :parent_id
          @change_parent_nodes[value] ||= []
          @change_parent_nodes[value].push(node.id)
        when :root_id
          @change_root_nodes[value] ||= []
          @change_root_nodes[value].push(node.id)
        when :sort
          @change_sort_nodes.push(node.id)
        else
        end
      end
    end

    def update_transfer_info(opts = {}, node)
      opts.each do |key, value|
        case key.to_sym
        when :depth
          next if node.instance_variable_get(:@left_depth) == value
          node.instance_variable_set(:@left_depth, value)
          @change_depth_nodes[value] ||= []
          @change_depth_nodes[value].push(node.id)
        when :parent_id
          next if node.instance_variable_get(:@left_parent_id) == value
          node.instance_variable_set(:@left_parent_id, value)
          @change_parent_nodes[value] ||= []
          @change_parent_nodes[value].push(node.id)
        when :root_id
          next if node.instance_variable_get(:@left_root_id) == value
          node.instance_variable_set(:@left_root_id, value)
          @change_root_nodes[value] ||= []
          @change_root_nodes[value].push(node.id)
        when :sort
          next if node.sort == value
          node.sort = value
          @change_sort_nodes.push(node.id)
        else
        end
      end
    end
  end
end
