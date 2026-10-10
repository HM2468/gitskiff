module OperateLogs
  module Queries
    # Also the base of WikiEntryQuery: both read the target's own operate_logs.
    class TicketQuery
      ALLOWED_SORTS = %w[id created_at].freeze
      DEFAULT_LIMIT = 50
      MAX_LIMIT     = 100

      def initialize(ticket:, current_user:)
        @target       = ticket
        @current_user = current_user
      end

      def call(params = {})
        scope = base_scope
        scope = apply_cursor(scope, params)
        scope = apply_sort(scope, params)
        scope = apply_limit(scope, params)
        scope
      end

      private

      def base_scope
        @target.operate_logs
               .includes(:user, :before_change, :after_change, :through)
               .select(
                 :id, :state_type, :user_id, :change_type,
                 :before_change_id, :before_change_value,
                 :after_change_id,  :after_change_value,
                 :through_id, :through_type,
                 :ticket_field_id, :metadata, :created_at
               )
      end

      def apply_cursor(scope, params)
        scope = scope.where('operate_logs.id < ?', params[:before_id]) if params[:before_id].present?
        scope = scope.where('operate_logs.id > ?', params[:after_id])  if params[:after_id].present?
        # legacy cursor params
        scope = scope.where('operate_logs.id < ?', params[:prev_id])   if params[:prev_id].present?
        scope = scope.where('operate_logs.id > ?', params[:last_id])   if params[:last_id].present?
        scope
      end

      def apply_sort(scope, params)
        col = ALLOWED_SORTS.include?(params[:sort].to_s) ? params[:sort].to_sym : :id
        dir = params[:direction].to_s.downcase == 'asc' ? :asc : :desc
        scope.order(col => dir)
      end

      def apply_limit(scope, params)
        limit = params[:limit].to_i
        limit = DEFAULT_LIMIT if limit <= 0
        limit = MAX_LIMIT if limit > MAX_LIMIT
        scope.limit(limit)
      end
    end
  end
end
