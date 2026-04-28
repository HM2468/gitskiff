module Tickets
  class OperatorLogService
    include PunditCan
    attr_accessor :ticket, :current_user, :team, :params
    def initialize(ticket, current_user, team, params = {})
      @ticket = ticket
      @current_user = current_user
      @team = team
      @params = params
    end

    def execute
      if team.present? && !can?(current_user, :access, team)
        return OperateLog.none
      end

      operate_logs = ticket.operate_logs
      operate_log_ids = operate_logs.select { |log| log.can_read_link?(current_user) }.collect(&:id)
      operate_logs = operate_logs.where(id: operate_log_ids)
      filter(operate_logs)
    end

    private

    def filter(operate_logs)
      operate_logs = operate_logs.where('id < ?', params[:prev_id]) if params[:prev_id].present?
      operate_logs = operate_logs.where('id > ?', params[:last_id]) if params[:last_id].present?

      if %w[created_at updated_at id].include?(params[:sort].to_s.downcase) && %w[asc desc].include?(params[:direction].to_s.downcase)
        operate_logs = operate_logs.order(params[:sort].to_sym => params[:direction].to_sym)
      end
      operate_logs = operate_logs.limit(params[:limit]) if params[:limit].present?

      operate_logs
    end
  end
end
