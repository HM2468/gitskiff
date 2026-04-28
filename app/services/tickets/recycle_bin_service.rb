module Tickets
  class RecycleBinServiceError < StandardError; end

  class RecycleBinService
    include PunditCan

    BULK_DEAL_TICKET_MAX_SIZE = 100

    attr_reader :current_user, :params

    #
    #
    # @param [Hash]    params
    #
    def initialize(current_user, team, params = {})
      @current_user = current_user
      @params = params
      @team = team
    end

    #
    #
    #
    def soft_delete_ticket
      ticket = find_ticket
      ActiveRecord::Base.transaction do
        delete_children(ticket)
        ticket_re_bin = init_ticket_recycle_bin(ticket)
        ticket_re_bin.parent_id = 0 unless TicketRecycleBin.where(id: ticket_re_bin.parent_id).exists?
        ticket_re_bin.updated_by_id = @current_user.id
        ticket_re_bin.save!
        after_ticket_delete(ticket)
        ticket.delete
      end
    end

    #
    #
    #
    #
    def delete_children(ticket)
      ticket.children.each do |child|
        after_ticket_delete(child)
        re_bin = init_ticket_recycle_bin(child)
        re_bin.save!
        delete_children(child) if child.children.present?
        child.delete
      end
    end

    #
    #
    #
    def ticket_detail
      ticket_recycle_bin = find_ticket_recycle_bin
      children = []
      ticket_recycle_bin.children.each do |ch|
        children << transfer_ticket_object(ch)
      end
      [ transfer_ticket_object(ticket_recycle_bin), children, ticket_recycle_bin.ticket_created_at ]
    end

    #
    #
    #
    def recover_ticket
      params[:ticket_ids] = params[:ticket_ids].map { |id| id.to_i }
      ticket_recycle_bins = find_ticket_recycle_bin('bulk')
      result = init_result
      need_recover_children = params[:recover_children]
      ticket_recycle_bins.each do |ticket_recycle_bin|
        children = ticket_recycle_bin.children
        unless recover_operate(transfer_ticket_object(ticket_recycle_bin))
          ticket_recycle_bin.update({ parent_id: 0, root_id: 0, depth: 0 }) unless ticket_recycle_bin.parent_id.zero?
          result[:count] += 1
          result[:fail_idents] << ticket_recycle_bin.ident
          result[:message] << { ident: ticket_recycle_bin.ident, title: ticket_recycle_bin.title, message: 'No permission to delete tickets' }
          result = recover_children(children, need_recover_children, result, false) if need_recover_children && children.present?
          next
        end
        ticket_recycle_bin.parent_id = 0 if params[:ticket_ids].exclude?(ticket_recycle_bin.parent_id)
        ActiveRecord::Base.transaction do
          result = create_ticket(ticket_recycle_bin, result)
          result = recover_children(children, need_recover_children, result, true)
          creat_operate_log(ticket_recycle_bin, OperateLog::RECOVER_TICKET)
          ticket_recycle_bin.destroy
          result[:count] += 1
        end
      rescue => ex
        result[:count] += 1
        result[:fail_idents] << ticket_recycle_bin.ident
        result[:message] << { ident: ticket_recycle_bin.ident, title: ticket_recycle_bin.title, message: ex.message }
      end
      result
    end

    #
    #
    #
    #
    def recover_operate(ticket)
      return true if @team.is_admin?(current_user)
      if ticket.repo_id.positive?
        repo = ticket.repo
        if repo.blank?
          return owner?(ticket)
        end
        return true if repo&.visibility_public? && owner?(ticket)
        RepoPolicy.new(current_user, repo).destroy_ticket! do
          owner?(ticket) ? true : false
        end
      elsif @team.present?
        if ticket.project_id.positive?
          project = ticket.project
          if project.blank?
            return owner?(ticket)
          end
          ProjectPolicy.new(current_user, ticket.project).destroy_ticket! do
            owner?(ticket) ? true : false
          end
        else
          TeamPolicy.new(current_user, @team).destroy_ticket! do
            owner?(ticket) ? true : false
          end
        end
      else
        false
      end
    end

    #
    #
    #
    #
    def owner?(ticket)
      current_user.present? && current_user.id == ticket.author_id
    end

    #
    #
    #
    #
    def recover_children(children, need_recover_children, result, parent_had_recover_operate)
      children.each do |child|
        next if params[:ticket_ids].include?(child.id)
        if need_recover_children
          has_recover_operate = recover_operate(transfer_ticket_object(child))
          unless has_recover_operate
            result[:count] += 1
            result[:fail_idents] << child.ident
            result[:message] << { ident: child.ident, title: child.title, message: 'No permission to delete tickets' }
            child.update({ parent_id: 0, root_id: 0, depth: 0 }) if parent_had_recover_operate != has_recover_operate
            result = recover_children(child.children, need_recover_children, result, false) if child.children.present?
            next
          end
          result[:count] += 1
          result = create_ticket(child, result)
          child.destroy
        else
          child.update({ parent_id: 0, root_id: 0, depth: 0 })
        end
        creat_operate_log(child, OperateLog::RECOVER_TICKET)
        result = recover_children(child.children, need_recover_children, result, true) if child.children.present? && need_recover_children
      end
      result
    end

    #
    #
    #
    #
    def create_ticket(ticket_recycle_bin, result)
      begin
        ActiveRecord::Base.transaction do
          ticket = transfer_ticket_object(ticket_recycle_bin)
          unless ticket.milestone_id.zero?
            ticket_recycle_bin.milestone_id = 0 if ticket.milestone.blank?
          end
          unless ticket.scrum_version_id.zero?
            ticket_recycle_bin.scrum_version_id = 0 if ticket.scrum_version.blank?
          end
          unless ticket.scrum_sprint_id.zero?
            ticket_recycle_bin.scrum_sprint_id = 0 if ticket.scrum_sprint.blank?
          end
          unless ticket.repo_id.zero?
            ticket_recycle_bin.repo_id = 0 if ticket.repo.blank?
          end
          unless ticket.project_id.zero?
            ticket_recycle_bin.project_id = 0 if ticket.project.blank?
          end
          ticket_attributes = ticket_recycle_bin.attributes
          ticket_attributes.delete('ticket_id')
          ticket_attributes.delete('delete_by')
          ticket_attributes['created_at'] = ticket_attributes['ticket_created_at']
          ticket_attributes.delete('ticket_created_at')
          ticket_attributes['updated_at'] = Time.now
          columns = ticket_attributes.keys.join(', ')
          values = ticket_attributes.values.map { |v| ActiveRecord::Base.connection.quote(v) }.join(', ')
          ActiveRecord::Base.connection.execute("INSERT INTO \"tickets\" (#{columns}) VALUES (#{values})")
          ticket = Ticket.find_by(id: ticket_recycle_bin.ticket_id)
          ticket.workload&.send(:sync_deleted_duration, true, '-')
          result[:success_count] += 1
          result[:success_idents] << ticket_recycle_bin.ident
        end
      rescue => ex
        result[:count] += 1
        result[:fail_idents] << ticket_recycle_bin.ident
        result[:message] << { ident: ticket_recycle_bin.ident, title: ticket_recycle_bin.title, message: ex.message }
      end
      result
    end

    #
    #
    #
    def hard_delete_ticket
      result = init_result
      params[:ticket_ids] = params[:ticket_ids].map { |id| id.to_i }
      ticket_recycle_bins = find_ticket_recycle_bin('bulk')
      ticket_recycle_bins.each do |ticket_recycle_bin|
        # ActiveRecord::Base.transaction do
        ticket = transfer_ticket_object(ticket_recycle_bin)
        ticket.updated_by_id = @current_user.id
        WebHook.execute(:ticket_hooks, ticket, action: 'delete')
        result = hard_delete_children_ticket(ticket_recycle_bin, params[:delete_children], result)
        delete_linked_data(ticket)
        result[:success_idents] << ticket_recycle_bin.ident
        result[:success_count] += 1
        ticket_recycle_bin.destroy
        result[:count] += 1
        # end
      rescue => ex
        result[:count] += 1
        result[:fail_idents] << ticket_recycle_bin.ident
        result[:message] << { ident: ticket_recycle_bin.ident, title: ticket_recycle_bin.title, message: ex.message }
      end
      result
    end

    #
    #
    #
    #
    def hard_delete_children_ticket(ticket_recycle_bin, delete_children, result)
      ticket_recycle_bin.children.each do |child|
        next if params[:ticket_ids].include?(child.id)
        if delete_children
          ticket = transfer_ticket_object(child)
          ticket.updated_by_id = @current_user.id
          delete_linked_data(ticket)
          WebHook.execute(:ticket_hooks, ticket, action: 'delete')
          child.destroy
          result[:success_idents] << ticket_recycle_bin.ident
          result[:success_count] += 1
          result[:count] += 1
        else
          child.update({ parent_id: 0, root_id: 0, depth: 0 })
        end
        result = hard_delete_children_ticket(child, delete_children, result) if child.children.present?
      end
      result
    end

    #
    #
    #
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

    #
    #
    #
    def operate_auth
      operate_auth = {
        can_global_operate: false,
        operate_auth: {}
      }
      if @team.is_admin?(current_user)
        operate_auth[:can_global_operate] = true
      elsif !can?(current_user, :read_ticket, @team)
        operate_auth[:can_global_operate] = false
      else
        @team.ticket_recycle_bins.where(ticket_id: params[:ticket_ids].split(',')).each do |ticket|
          operate_auth[:operate_auth][ticket.id] = { recover_operate: recover_operate(transfer_ticket_object(ticket)) }
        end
      end
      operate_auth
    end

    #
    #
    #
    def auths
      { recover_operate: can?(current_user, :destroy, transfer_ticket_object(find_ticket_recycle_bin)) }
    end

    #
    #
    #
    def as_table
      ticket_recycle_bins = TeamPolicy::Scope.new(current_user, @team).resolve_ticket_recycle_bins
      ticket_recycle_bins = filter(ticket_recycle_bins)
      params[:sort] = 'ticket_created_at' if params[:sort] == 'created_at'
      params[:sort] = 'created_at' if params[:sort] == 'ticket_deleted_at'
      ticket_recycle_bins = sort_by_field(ticket_recycle_bins, params[:sort], params[:direction])
      count = ticket_recycle_bins.count
      child_map = @team.ticket_recycle_bins.where(parent_id: ticket_recycle_bins.pluck(:id)).group(:parent_id).count
      ticket_recycle_bins = ticket_recycle_bins.page(params[:page]).per(params[:per_page])
      [ ticket_recycle_bins, count, child_map ]
    end

    #
    #
    #
    def notes
      ticket = transfer_ticket_object(find_ticket_recycle_bin)
      notes = ticket.notes
      sort, direction = sort_way_fields
      if sort.present? && direction.present?
        notes = notes.order(sort.to_sym => direction.to_sym)
      end
      notes
    end

    #
    #
    #
    def operate_logs
      ticket = transfer_ticket_object(find_ticket_recycle_bin)
      service = ::Tickets::OperatorLogService.new(ticket, current_user, @team, params)
      operate_logs = service.execute
      operate_logs.includes(:user, :operated_by, :before_change, :after_change, :through)
    end

    #
    #
    #
    def find_ticket
      ticket = if params[:qt] == 'ident'
                @team.tickets.find_by(ident: params[:ticket_id])
               else
                @team.tickets.find_by(id: params[:ticket_id])
               end
      raise RecycleBinServiceError.new('Ticket not found') if ticket.blank?
      ticket
    end

    #
    #
    #
    #
    def find_ticket_recycle_bin(find_type = nil)
      if find_type == 'bulk'
        ticket_recycle_bins = if @params[:qt] == 'ident'
                               @team.ticket_recycle_bins.where(ident: @params[:ticket_ids])
                              else
                               @team.ticket_recycle_bins.where(id: @params[:ticket_ids])
                              end
      else
        ticket_recycle_bin = if @params[:qt] == 'ident'
                              @team.ticket_recycle_bins.find_by(ident: @params[:ticket_id])
                             else
                              @team.ticket_recycle_bins.find_by(id: @params[:ticket_id])
                             end
      end
      raise RecycleBinServiceError.new('Ticket not found') if ticket_recycle_bin.blank? && ticket_recycle_bins.blank?
      ticket_recycle_bins.present? ? ticket_recycle_bins : ticket_recycle_bin
    end

    #
    #
    #
    #
    def transfer_ticket_object(ticket_recycle_bin)
      ticket_attributes = ticket_recycle_bin.attributes
      ticket_attributes.delete('ticket_id')
      ticket_attributes.delete('delete_by')
      ticket_attributes.delete('ticket_created_at')
      ticket = Ticket.new(ticket_attributes)
      ticket.id = ticket_recycle_bin.ticket_id
      ticket
    end

    #
    #
    #
    #
    def delete_cache(keys)
      Rails.cache.delete_multi(Array(keys))
    end

    #
    #
    #
    #
    def sort_way_fields(sort_key = %w[name created_at updated_at last_push_at closed_at])
      sort_direction = %w[asc desc ASC DESC]
      if sort_key.include?(params[:sort]) && sort_direction.include?(params[:direction])
        [ params[:sort], params[:direction] ]
      end
    end

    #
    #
    #
    #
    def filter(ticket_recycle_bins)
      ticket_recycle_bins = ticket_recycle_bins.where(parent_id: params[:parent_id]) if params[:parent_id].present? && params[:search].blank?
      ticket_recycle_bins = filter_ticket_with_conditions(ticket_recycle_bins)
      if params[:search].present?
        keyword = params[:search].to_s.strip
        ticket_recycle_bins = ticket_recycle_bins.where('"ticket_recycle_bins".ident LIKE :ident OR "ticket_recycle_bins".title LIKE :title', ident: "#{keyword.sub(/^#/, '')}%", title: "%#{keyword}%")
      end
      ticket_recycle_bins
    end

    #
    #
    #
    #
    def sort_by_field(ticket_recycle_bins, filed, sort_way)
      filed ||= 'created_at'
      sort_way ||= 'desc'
      ticket_recycle_bins.order("#{filed} #{sort_way}")
    end

    #
    #
    #
    #
    def filter_ticket_with_conditions(ticket_recycle_bins)
      if params[:filter_conditions].present?
        params[:filter_conditions].each do |condition|
          if condition[:property] == 'ticket_type'
            ticket_recycle_bins = ticket_recycle_bins.where(ticket_type_id: condition[:value])
            next
          end
          if condition[:property] == 'ticket_project'
            ticket_recycle_bins = ticket_recycle_bins.where(project_id: condition[:value])
            next
          end
          if condition[:property] == 'ticket_repo'
            ticket_recycle_bins = ticket_recycle_bins.where(repo_id: condition[:value])
            next
          end
          if condition[:property] == 'ticket_author'
            ticket_recycle_bins = ticket_recycle_bins.where(author_id: condition[:value])
            next
          end
          if condition[:property] == 'ticket_delete_by'
            ticket_recycle_bins = ticket_recycle_bins.where(delete_by: condition[:value])
            next
          end
          if condition[:property] == 'ticket_created_at'
            ticket_recycle_bins = filter_with_date('ticket_created_at', condition, ticket_recycle_bins)
            next
          end
          if condition[:property] == 'ticket_deleted_at'
            ticket_recycle_bins = filter_with_date('created_at', condition, ticket_recycle_bins)
          end
        end
      end
      ticket_recycle_bins
    end

    #
    #
    #
    #
    def filter_with_date(field, condition, ticket_recycle_bins)
      comparator = case condition[:comparator]
                   when 'greater_than'
                     '>'
                   when 'less_than'
                     '<'
                   when 'less_than_or_equal'
                     '<='
                   when 'greater_than_or_equal'
                     '>='
                   end
      if comparator.present?
        ticket_recycle_bins = ticket_recycle_bins.where("#{field} #{comparator} '#{condition[:value]}'")
      elsif condition[:comparator] == 'between' && condition[:value].present?
        date = condition[:value].split('-')
        ticket_recycle_bins = ticket_recycle_bins.where("#{field} between '#{date[0]}' and '#{date[1]}'")
      end
      ticket_recycle_bins
    end

    #
    #
    #
    #
    def init_ticket_recycle_bin(ticket)
      create_params = ticket.attributes
      create_params['ticket_created_at'] = create_params['created_at']
      create_params.delete('created_at')
      create_params.delete('updated_at')
      ticket_re_bin = TicketRecycleBin.new(create_params)
      ticket_re_bin.delete_by = current_user.id
      ticket_re_bin.ticket_id = ticket.id
      ticket_re_bin
    end

    #
    #
    #
    #
    def after_ticket_delete(ticket)
      raise RecycleBinServiceError.new('The current ticket has multiple participants and you cannot delete this ticket. If you need to delete it, please contact the repository author or administrator.') if ticket.contain_action_other_than_the_creator? && !@team.is_admin?(current_user)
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

    #
    #
    #
    #
    def delete_linked_data(ticket)
      ticket.ticket_info&.destroy
      # has_one :ticket_info, dependent: :destroy
      ticket.task_assignments&.each do |task_assignment|
        task_assignment.destroy(current_user)
      end
      ticket.events&.destroy_all
      # has_many :events, as: :target, dependent: :delete_all
      Event.create({
                     target_type: 'Ticket',
                     target_id: ticket.id,
                     title: ticket.title,
                     repo_id: ticket.repo_id,
                     action: Event::DESTROYED,
                     author_id: current_user.id,
                     team_id: @team.id
                   })
      UserNotification.where(target_type: 'Ticket', target_id: ticket.id)&.delete_all
      # has_many :task_assignments, as: :targetable, dependent: :delete_all
      ticket.related_tickets&.destroy_all
      # has_many :related_tickets, through: :related_ticket_tasks, source: :targetable, source_type: 'Ticket'
      ticket.related_ticket_tasks&.destroy_all
      # has_many :related_ticket_tasks, -> { where({ task_type: 'ticketRelatedTicket', targetable_type: 'Ticket' }) }, as: :assignmentable, class_name: "TaskAssignment", dependent: :delete_all
      ticket.related_pr_tasks&.destroy_all
      # has_many :related_pr_tasks, -> { where({ task_type: 'relatedticket', assignmentable_type: 'PullRequest' }) }, as: :targetable, class_name: "TaskAssignment", dependent: :delete_all
      ticket.ticket_collaborators&.destroy_all
      # has_many :ticket_collaborators, dependent: :delete_all
      ticket.operate_logs&.destroy_all
      # has_many :operate_logs, as: :target, source_type: "Ticket", dependent: :delete_all, inverse_of: :target
      ticket.ticket_description&.destroy
      # has_many :children, class_name: :Ticket, foreign_key: :parent_id, dependent: :destroy
      ticket.label_ticket_refs&.destroy_all
      # has_many :label_ticket_refs, class_name: "LabelTicketRef", foreign_key: "ticket_id", dependent: :delete_all
      ticket.pre_link_refs&.destroy_all
      # has_many :pre_link_refs, class_name: 'TicketDependence', foreign_key: 'latter_ticket_id', dependent: :delete_all
      ticket.latter_link_refs&.destroy_all
      # has_many :latter_link_refs, class_name: 'TicketDependence', foreign_key: 'pre_ticket_id', dependent: :delete_all
      ticket.ticket_collections&.destroy_all
      # has_many :ticket_collections, dependent: :delete_all
      ticket.kanban_column_ticket_refs&.destroy_all
      # has_many :kanban_column_ticket_refs, dependent: :delete_all
      ticket.migrate_ticket_refs&.destroy
      # has_many :migrate_ticket_refs, dependent: :destroy
      ticket.ticket_doc_node_refs&.destroy_all
      # has_many :ticket_doc_node_refs, dependent: :destroy_all
      ticket.ticket_description&.destroy
      # has_one :ticket_description, dependent: :destroy
      ticket.ticket_extras&.destroy_all
      # has_many :ticket_extras, foreign_key: :ticket_id, class_name: 'TicketExtra', dependent: :delete_all
      ticket.ticket_versions&.destroy_all
      # has_many :ticket_versions, dependent: :delete_all
    end

    #
    #
    #
    #
    def creat_operate_log(ticket, state_type)
      OperateLog.create!(
        {
          target_id: ticket.id,
          target_type: 'Ticket',
          user_id: current_user.id,
          state_type:,
          operated_by_id: current_user.id,
          operated_by_type: 'User'
        }
      )
    end
  end
end
