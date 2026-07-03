module OperateLogs
  module Writers
    class BaseWriter
      AC = OperateLogs::ActionCode

      attr_reader :target, :user, :action_code, :payload

      def initialize(target:, user:, action_code:, **payload)
        @target      = target
        @user        = user
        @action_code = action_code
        @payload     = payload
      end

      def write
        OperateLog.create!(base_attrs.merge(build_columns))
      end

      def self.bulk_write(rows)
        return if rows.blank?
        OperateLog.import(rows.map { |r| OperateLog.new(r) }, validate: false)
      end

      private

      def base_attrs
        {
          target_id:   target.id,
          target_type: target.class.name,
          user_id:     user&.id,
          state_type:  action_code,
          created_at:  Time.current,
          updated_at:  Time.current
        }
      end

      def build_columns
        raise NotImplementedError, "#{self.class}#build_columns not implemented"
      end

      def extract_id(obj)
        obj.is_a?(ActiveRecord::Base) ? obj.id : nil
      end

      def extract_snapshot(obj)
        return nil if obj.nil?
        return obj.to_s if obj.is_a?(String) || obj.is_a?(Numeric)
        method = ::TicketOperateLog.value_base(obj.class.name)
        obj.send(method).to_s
      rescue StandardError
        nil
      end
    end
  end
end
