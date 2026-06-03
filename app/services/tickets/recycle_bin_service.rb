module Tickets
  class RecycleBinServiceError < StandardError; end

  class RecycleBinService
    include PunditCan

    BULK_DEAL_TICKET_MAX_SIZE = 100

    attr_reader :current_user, :params

    def initialize(current_user, team, params = {})
      @current_user = current_user
      @params = params
      @team = team
    end

    #
    # Move a live ticket into the recycle bin (soft delete).
    #
    def soft_delete_ticket
      ticket = find_ticket
      ActiveRecord::Base.transaction do
        delete_children(ticket)
        after_ticket_delete(ticket)
        ticket.soft_delete!(current_user.id)
      end
    end

    #
    # Recursively soft-delete child tickets.
    #
    def delete_children(ticket)
      ticket.children.each do |child|
        after_ticket_delete(child)
        delete_children(child) if child.children.present?
        child.soft_delete!(current_user.id)
      end
    end

    #
    # Return detail of a single deleted ticket.
    #
    def ticket_detail
      ticket = find_ticket_recycle_bin
      children = ticket.children.deleted.map { |ch| ch }
      [ ticket, children, ticket.ticket_created_at ]
    end

    #
    # Recover one or more deleted tickets.
    #
    def recover_ticket
      params[:ticket_ids] = params[:ticket_ids].map(&:to_i)
      tickets = find_ticket_recycle_bin('bulk')
      result = init_result
      need_recover_children = params[:recover_children]
      tickets.each do |ticket|
        children = ticket.children.deleted
        unless recover_operate(ticket)
          ticket.update(parent_id: 0, root_id: 0, depth: 0) unless ticket.parent_id.zero?
          result[:count] += 1
          result[:fail_idents] << ticket.ident
          result[:message] << { ident: ticket.ident, title: ticket.title, message: 'No permission to delete tickets' }
          result = recover_children(children, need_recover_children, result, false) if need_recover_children && children.present?
          next
        end
        ticket.parent_id = 0 if params[:ticket_ids].exclude?(ticket.parent_id)
        ActiveRecord::Base.transaction do
          recover_ticket_record(ticket, result)
          result = recover_children(children, need_recover_children, result, true)
          creat_operate_log(ticket, OperateLog::RECOVER_TICKET)
          result[:count] += 1
        end
      rescue => ex
        result[:count] += 1
        result[:fail_idents] << ticket.ident
        result[:message] << { ident: ticket.ident, title: ticket.title, message: ex.message }
      end
      result
    end

    def recover_operate(ticket)
      return true if current_user&.super_admin?

      if ticket.repo_id.positive?
        repo = ticket.repo
        return owner?(ticket) if repo.blank?
        return true if repo&.visibility_public? && owner?(ticket)
        RepoPolicy.new(current_user, repo).destroy_ticket! do
          owner?(ticket) ? true : false
        end
      elsif @team.present?
        TeamPolicy.new(current_user, @team).destroy_ticket! do
          owner?(ticket) ? true : false
        end
      else
        false
      end
    end

    def owner?(ticket)
      current_user.present? && current_user.id == ticket.author_id
    end

    def recover_children(children, need_recover_children, result, parent_had_recover_operate)
      children.each do |child|
        next if params[:ticket_ids].include?(child.id)
        if need_recover_children
          has_recover_operate = recover_operate(child)
          unless has_recover_operate
            result[:count] += 1
            result[:fail_idents] << child.ident
            result[:message] << { ident: child.ident, title: child.title, message: 'No permission to delete tickets' }
            child.update(parent_id: 0, root_id: 0, depth: 0) if parent_had_recover_operate != has_recover_operate
            result = recover_children(child.children.deleted, need_recover_children, result, false) if child.children.deleted.present?
            next
          end
          result[:count] += 1
          recover_ticket_record(child, result)
          child.recover!
        else
          child.update(parent_id: 0, root_id: 0, depth: 0)
        end
        creat_operate_log(child, OperateLog::RECOVER_TICKET)
        result = recover_children(child.children.deleted, need_recover_children, result, true) if child.children.deleted.present? && need_recover_children
      end
      result
    end

    #
    # Validate associations and recover (un-soft-delete) a ticket.
    #
    def recover_ticket_record(ticket, result)
      ticket.milestone_id    = 0 if !ticket.milestone_id.zero?  && ticket.milestone.blank?
      ticket.scrum_version_id = 0 if !ticket.scrum_version_id.zero? && ticket.scrum_version.blank?
      ticket.scrum_sprint_id  = 0 if !ticket.scrum_sprint_id.zero?  && ticket.scrum_sprint.blank?
      ticket.repo_id          = 0 if !ticket.repo_id.zero?          && ticket.repo.blank?

      ticket.recover!
      ticket.workload&.send(:sync_deleted_duration, true, '-')
      result[:success_count] += 1
      result[:success_idents] << ticket.ident
    rescue => ex
      result[:count] += 1
      result[:fail_idents] << ticket.ident
      result[:message] << { ident: ticket.ident, title: ticket.title, message: ex.message }
    end

    #
    # Permanently delete tickets from the recycle bin.
    #
    def hard_delete_ticket
      result = init_result
      params[:ticket_ids] = params[:ticket_ids].map(&:to_i)
      tickets = find_ticket_recycle_bin('bulk')
      tickets.each do |ticket|
        ticket.updated_by_id = @current_user.id
        WebHook.execute(:ticket_hooks, ticket, action: 'delete')
        result = hard_delete_children_ticket(ticket, params[:delete_children], result)
        delete_linked_data(ticket)
        result[:success_idents] << ticket.ident
        result[:success_count] += 1
        ticket.destroy
        result[:count] += 1
      rescue => ex
        result[:count] += 1
        result[:fail_idents] << ticket.ident
        result[:message] << { ident: ticket.ident, title: ticket.title, message: ex.message }
      end
      result
    end

    def hard_delete_children_ticket(ticket, delete_children, result)
      ticket.children.deleted.each do |child|
        next if params[:ticket_ids].include?(child.id)
        if delete_children
          child.updated_by_id = @current_user.id
          delete_linked_data(child)
          WebHook.execute(:ticket_hooks, child, action: 'delete')
          child.destroy
          result[:success_idents] << child.ident
          result[:success_count] += 1
          result[:count] += 1
        else
          child.update(parent_id: 0, root_id: 0, depth: 0)
        end
        result = hard_delete_children_ticket(child, delete_children, result) if child.children.deleted.present?
      end
      result
    end

    def init_result
      {
        count: 0,
        message: [],
        status: true,
        success_count: 0,
        success_idents: [],
        fail_idents: []
      }
    end

    def operate_auth
      operate_auth = { can_global_operate: false, operate_auth: {} }
      if current_user&.super_admin?
        operate_auth[:can_global_operate] = true
      elsif !can?(current_user, :read_ticket, @team)
        operate_auth[:can_global_operate] = false
      else
        @team.tickets.deleted.where(id: params[:ticket_ids].to_s.split(',')).each do |ticket|
          operate_auth[:operate_auth][ticket.id] = { recover_operate: recover_operate(ticket) }
        end
      end
      operate_auth
    end

    def auths
      { recover_operate: can?(current_user, :destroy, find_ticket_recycle_bin) }
    end

    def as_table
      tickets = TeamPolicy::Scope.new(current_user, @team).resolve_ticket_recycle_bins
      tickets = filter(tickets)
      params[:sort] = 'created_at' if params[:sort].in?(%w[ticket_created_at ticket_deleted_at])
      tickets = sort_by_field(tickets, params[:sort], params[:direction])
      count = tickets.count
      child_map = @team.tickets.deleted.where(parent_id: tickets.pluck(:id)).group(:parent_id).count
      tickets = tickets.page(params[:page]).per(params[:per_page])
      [ tickets, count, child_map ]
    end

    def notes
      ticket = find_ticket_recycle_bin
      notes = ticket.notes
      sort, direction = sort_way_fields
      notes = notes.order(sort.to_sym => direction.to_sym) if sort.present? && direction.present?
      notes
    end

    def operate_logs
      ticket = find_ticket_recycle_bin
      service = ::Tickets::OperatorLogService.new(ticket, current_user, @team, params)
      service.call.includes(:user, :operated_by, :before_change, :after_change, :through)
    end

    def find_ticket
      ticket = if params[:qt] == 'ident'
                 @team.tickets.active.find_by(ident: params[:ticket_id])
               else
                 @team.tickets.active.find_by(id: params[:ticket_id])
               end
      raise RecycleBinServiceError.new('Ticket not found') if ticket.blank?
      ticket
    end

    def find_ticket_recycle_bin(find_type = nil)
      if find_type == 'bulk'
        tickets = if @params[:qt] == 'ident'
                    @team.tickets.deleted.where(ident: @params[:ticket_ids])
                  else
                    @team.tickets.deleted.where(id: @params[:ticket_ids])
                  end
        raise RecycleBinServiceError.new('Ticket not found') if tickets.empty?
        tickets
      else
        ticket = if @params[:qt] == 'ident'
                   @team.tickets.deleted.find_by(ident: @params[:ticket_id])
                 else
                   @team.tickets.deleted.find_by(id: @params[:ticket_id])
                 end
        raise RecycleBinServiceError.new('Ticket not found') if ticket.blank?
        ticket
      end
    end

    private

    def delete_cache(keys)
      Rails.cache.delete_multi(Array(keys))
    end

    def sort_way_fields(sort_key = %w[name created_at updated_at last_push_at closed_at])
      sort_direction = %w[asc desc ASC DESC]
      if sort_key.include?(params[:sort]) && sort_direction.include?(params[:direction])
        [ params[:sort], params[:direction] ]
      end
    end

    def filter(tickets)
      tickets = tickets.where(parent_id: params[:parent_id]) if params[:parent_id].present? && params[:search].blank?
      tickets = filter_ticket_with_conditions(tickets)
      if params[:search].present?
        keyword = params[:search].to_s.strip
        tickets = tickets.where('"tickets".ident LIKE :ident OR "tickets".title LIKE :title',
                                ident: "#{keyword.sub(/^#/, '')}%", title: "%#{keyword}%")
      end
      tickets
    end

    def sort_by_field(tickets, field, sort_way)
      field    ||= 'deleted_at'
      sort_way ||= 'desc'
      tickets.order("#{field} #{sort_way}")
    end

    def filter_ticket_with_conditions(tickets)
      return tickets unless params[:filter_conditions].present?

      params[:filter_conditions].each do |condition|
        tickets = case condition[:property]
                  when 'ticket_type'      then tickets.where(ticket_type_id: condition[:value])
                  when 'ticket_repo'      then tickets.where(repo_id: condition[:value])
                  when 'ticket_author'    then tickets.where(author_id: condition[:value])
                  when 'ticket_delete_by' then tickets.where(delete_by: condition[:value])
                  when 'ticket_created_at' then filter_with_date('created_at', condition, tickets)
                  when 'ticket_deleted_at' then filter_with_date('deleted_at', condition, tickets)
                  else tickets
                  end
      end
      tickets
    end

    def filter_with_date(field, condition, tickets)
      comparator = case condition[:comparator]
                   when 'greater_than'          then '>'
                   when 'less_than'             then '<'
                   when 'less_than_or_equal'    then '<='
                   when 'greater_than_or_equal' then '>='
                   end
      if comparator.present?
        tickets.where("#{field} #{comparator} ?", condition[:value])
      elsif condition[:comparator] == 'between' && condition[:value].present?
        date = condition[:value].split('-')
        tickets.where("#{field} BETWEEN ? AND ?", date[0], date[1])
      else
        tickets
      end
    end

    def after_ticket_delete(ticket)
      msg = 'The current ticket has multiple participants and you cannot delete this ticket. If you need to delete it, please contact the repository author or administrator.'
      raise RecycleBinServiceError.new(msg) if ticket.contain_action_other_than_the_creator? && !current_user.super_admin?
      TicketChangeRecord.create(ticket_id: ticket.id, action: TicketChangeRecord::DELETE_RECORD)

      keys = [ "#{Ticket::COUNT_HASH_KEY}#{ticket.repo_id}" ]
      keys << "#{Ticket::COUNT_GROUP_TICKETS}#{ticket.try(:repo).try(:namespace_id)}"
      keys << "@ticket_assignee@:#{ticket.id}"
      keys << "@ticket_milestone@:#{ticket.id}"
      delete_cache keys

      ticket.workload&.update(ticket_type_id: ticket.ticket_type_id, target_ident: ticket.ident, target_title: ticket.title)
      ticket.workload&.send(:sync_deleted_duration, true, '+')

      creat_operate_log(ticket, OperateLog::MOVE_TO_TRASH)
    end

    def delete_linked_data(ticket)
      ticket.task_assignments&.each { |ta| ta.destroy(current_user) }
      ticket.events&.destroy_all
      Event.create(
        target_type: 'Ticket',
        target_id: ticket.id,
        title: ticket.title,
        repo_id: ticket.repo_id,
        action: Event::DESTROYED,
        author_id: current_user.id,
        team_id: @team.id
      )
      UserNotification.where(target_type: 'Ticket', target_id: ticket.id)&.delete_all
      ticket.related_tickets&.destroy_all
      ticket.related_ticket_tasks&.destroy_all
      ticket.related_pr_tasks&.destroy_all
      ticket.ticket_collaborators&.destroy_all
      ticket.operate_logs&.destroy_all
      ticket.ticket_description&.destroy
      ticket.label_ticket_refs&.destroy_all
      ticket.pre_link_refs&.destroy_all
      ticket.latter_link_refs&.destroy_all
      ticket.ticket_collections&.destroy_all
      ticket.kanban_column_ticket_refs&.destroy_all
      ticket.migrate_ticket_refs&.destroy
      ticket.wiki_entry_ticket_refs&.destroy_all
      ticket.ticket_extras&.destroy_all
      ticket.ticket_versions&.destroy_all
    end

    def creat_operate_log(ticket, state_type)
      OperateLog.create!(
        target_id: ticket.id,
        target_type: 'Ticket',
        user_id: current_user.id,
        state_type:,
        operated_by_id: current_user.id,
        operated_by_type: 'User'
      )
    end
  end
end
