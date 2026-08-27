# frozen_string_literal: true

module Tickets
  # Direct children of one ticket, for the dashboard list's expand-to-reveal
  # row (Tickets::DashboardListService only ever returns top-level tickets).
  # Reuses the same permission scope so a child never leaks past what the
  # user could already see in the flat list.
  class ChildrenListService < Service::TeamBase
    INCLUDES = Tickets::DashboardListService::INCLUDES

    # params[:parent_id] - required, the ticket whose direct children to list
    def call
      base_scope.where(parent_id: params[:parent_id]).includes(*INCLUDES).order(sort: :asc)
    end

    private

    def base_scope
      TeamPolicy::Scope.new(current_user, team).resolve_tickets
    end
  end
end
