module Tickets
  class OperatorLogService
    include PunditCan
    attr_accessor :ticket, :current_user, :team, :params

    def initialize(ticket, current_user, team, params = {})
      @ticket       = ticket
      @current_user = current_user
      @team         = team
      @params       = params
    end

    def call
      return OperateLog.none if team.present? && !can?(current_user, :access, team)
      OperateLogs::Queries::TicketQuery.new(ticket: ticket, current_user: current_user).call(params)
    end
  end
end
