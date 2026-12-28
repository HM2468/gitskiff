module OperateLogs
  module Queries
    class PrQuery
      def initialize(pr:, current_user:)
        @pr           = pr
        @current_user = current_user
      end

      def call(ids: nil)
        scope = @pr.operate_logs
                   .includes(:user, :operated_by, :before_change, :after_change)
                   .select(
                     :id, :state_type, :user_id,
                     :operated_by_id, :operated_by_type,
                     :change_type,
                     :before_change_id, :before_change_value,
                     :after_change_id,  :after_change_value,
                     :metadata, :created_at
                   )
        scope = scope.where(id: ids) if ids
        scope.order(id: :asc)
      end
    end
  end
end
