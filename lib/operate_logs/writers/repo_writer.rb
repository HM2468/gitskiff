module OperateLogs
  module Writers
    class RepoWriter < BaseWriter
      private

      def build_columns
        {
          before_change_value: payload[:before_change_value]&.to_s,
          after_change_value:  payload[:after_change_value]&.to_s,
          metadata:            payload[:meta]
        }.compact
      end
    end
  end
end
