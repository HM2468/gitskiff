module OperateLogs
  module Writers
    # KB doc activity: plain before/after snapshots (names, folder names) or
    # an attached record (AttachFile) passed as :after.
    class WikiEntryWriter < BaseWriter
      private

      def build_columns
        after = payload[:after]
        {
          change_type:         after.is_a?(ActiveRecord::Base) ? after.class.name : nil,
          after_change_id:     extract_id(after),
          before_change_value: payload[:before_change_value]&.to_s,
          after_change_value:  payload[:after_change_value]&.to_s || extract_snapshot(after),
          metadata:            payload[:meta]
        }.compact
      end
    end
  end
end
