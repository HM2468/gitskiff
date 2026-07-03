module OperateLogs
  module Writers
    class TicketWriter < BaseWriter
      AC = OperateLogs::ActionCode

      NOT_SET = [0, nil].freeze

      # Called from after_save callback: derives log entries from previous_changes.
      def self.from_changes(ticket, user:, through: nil)
        writer  = new(target: ticket, user: user, action_code: nil)
        entries = writer.send(:build_entries_from_changes, ticket.previous_changes, through)
        bulk_write(entries) if entries.any?
      end

      # Single-record write for association changes (label, collaborator, link, attach, etc.)
      def self.record(ticket:, user:, action:, before: nil, after: nil, through: nil, field_id: nil, **meta)
        new(
          target: ticket, user: user, action_code: action,
          before: before, after: after, through: through,
          field_id: field_id, meta: meta.presence
        ).write
      end

      private

      def build_columns
        {
          change_type:         change_type_for(payload[:before], payload[:after]),
          before_change_id:    extract_id(payload[:before]),
          before_change_value: extract_snapshot(payload[:before]),
          after_change_id:     extract_id(payload[:after]),
          after_change_value:  extract_snapshot(payload[:after]),
          through_id:          payload[:through]&.id,
          through_type:        payload[:through]&.class&.name,
          ticket_field_id:     payload[:field_id],
          metadata:            payload[:meta]
        }
      end

      def change_type_for(before, after)
        (before || after)&.class&.name
      end

      # Mirrors original TicketOperateLog#operate_log_entries logic.
      def build_entries_from_changes(changes_map, through)
        changes_map = changes_map.merge(target.custom_changes || {}) if target.respond_to?(:custom_changes)
        return [] if changes_map.blank?

        log_base = {
          target_id:   target.id,
          target_type: target.class.name,
          user_id:     user&.id,
          created_at:  Time.current,
          updated_at:  Time.current
        }

        is_new = changes_map.key?('id') && changes_map['id'].first.blank?
        if is_new
          log = log_base.merge(
            state_type:         AC::TICKET_CREATE,
            after_change_value: target.ticket_type&.title,
            after_change_id:    target.ticket_type&.id
          )
          attach_through!(log, through) if through
          return [log]
        end

        skip_attrs = target.respond_to?(:skip_operate_log_attrs) ? (target.skip_operate_log_attrs || []) : []
        entries = []

        changes_map.each do |key, value|
          next unless ::TicketOperateLog::TICKET_FIELD.include?(key)
          next if key == 'security_hole' && value[0] && !value[1]
          next if skip_attrs.include?(key)

          entry = build_change_entry(log_base, key, value, through)
          entries << entry if entry
        end

        entries
      rescue StandardError => e
        Gitskiff::AppLogger.error("TicketWriter#build_entries_from_changes error: #{e.message}")
        []
      end

      def build_change_entry(log_base, key, value, through)
        log = log_base.dup

        if ::TicketOperateLog::ATTRIBUTES.include?(key)
          plan_time = %w[plan_started_at deadline]
          time_keys = plan_time + %w[started_at finished_at]
          if time_keys.include?(key)
            return nil if value[0]&.to_s(:date_consec) == value[1]&.to_s(:date_consec) && plan_time.include?(key)
            value = [value[0]&.to_s(:date_to_sec), value[1]&.to_s(:date_to_sec)]
          end
          log[:before_change_value] = value[0]
          log[:after_change_value]  = value[1]

        elsif ::TicketOperateLog::BELONGS_TO.include?(key)
          change_class = ::TicketOperateLog.klass_base(key)
          value_method = ::TicketOperateLog.value_base(change_class)

          log[:change_type]      = change_class
          log[:before_change_id] = value[0]
          log[:after_change_id]  = value[1]

          unless NOT_SET.include?(log[:before_change_id])
            log[:before_change_value] = change_class.constantize.find(log[:before_change_id]).send(value_method)
          end
          unless NOT_SET.include?(log[:after_change_id])
            log[:after_change_value] = change_class.constantize.find(log[:after_change_id]).send(value_method)
          end
        end

        state_name = key == 'description' ? 'change_description' : nil
        before_val = log[:before_change_value] || log[:before_change_id]
        state_name ||= NOT_SET.include?(before_val) ? "ticket_set_#{key}" : "ticket_change_#{key}"
        code = AC.const_get(state_name.upcase) rescue nil
        return nil unless code

        log[:state_type] = code

        if through
          attach_through!(log, through)
        elsif log[:change_type] == 'TicketState' && target.respond_to?(:is_closed?) && target.is_closed? && target.respond_to?(:close_by) && target.close_by.present?
          attach_close_by!(log)
        end

        log
      rescue NameError
        nil
      end

      def attach_through!(log, through_obj)
        log[:through_type]  = through_obj.class.name
        log[:through_id]    = through_obj.id
        log[:user_id]       = through_obj.author_id if through_obj.is_a?(PullRequest)
      end

      def attach_close_by!(log)
        close_by = target.close_by
        if close_by.is_a?(String)
          log[:through_type]  = 'Commit'
          log[:metadata]      = { 'commit_sha' => close_by }
        else
          log[:through_id]    = close_by.id
          log[:through_type]  = close_by.class.name
          log[:user_id]       = close_by.author_id if close_by.is_a?(PullRequest)
        end
      end
    end
  end
end
