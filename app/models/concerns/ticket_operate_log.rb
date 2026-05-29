# frozen_string_literal: true

module TicketOperateLog
  extend ActiveSupport::Concern

  def add_operate_log_with(through_obj = nil)
    log_params = operate_log_entries(through_obj)
    OperateLog.batch_insert(log_params)
  end

  def operate_log_entries(through_obj)
    return [] if skip_notify

    changes_map = changes.presence || previous_changes.presence || {}
    changes_map = changes_map.merge(custom_changes || {})
    return [] if changes_map.blank?

    log_base = { user_id: updated_by_id, target_id: id, target_type: self.class.name }
    log_params = []

    is_new = changes_map.keys.include?('id') && changes_map['id'].first.blank?
    if is_new
      log = build_create_log(log_base, through_obj)
      log_params.push(log)
    else
      changes_map.each do |key, value|
        next unless ::TicketOperateLog::TICKET_FIELD.include?(key)
        next if key == 'security_hole' && value[0] && !value[1]
        next if (skip_operate_log_attrs || []).include?(key)

        log = build_change_log(log_base, key, value, through_obj)
        log_params.push(log) if log
      end
    end

    log_params
  rescue StandardError => e
    Gitskiff::AppLogger.error("Error in #{self.class}##{__method__}: #{e.message}")
    []
  end

  module ClassMethods
    def add_operate_log_with(tickets, through_obj = nil)
      log_params = []
      tickets.each do |ticket|
        next if ticket.skip_notify
        log_params += ticket.operate_log_entries(through_obj)
      end
      OperateLog.batch_insert(log_params)
    end
  end

  private

  def build_create_log(log_base, through_obj)
    log = log_base.merge(
      state_type:         ::TicketOperateLog::STATE_TYPE[:create],
      after_change_value: ticket_type.title,
      after_change_id:    ticket_type.id
    )
    attach_through_object(log, through_obj)
    log
  end

  def build_change_log(log_base, key, value, through_obj)
    log = log_base.dup

    if ::TicketOperateLog::ATTRIBUTES.include?(key)
      plan_time = %w[plan_started_at deadline]
      if (plan_time + %w[started_at finished_at]).include?(key)
        return nil if value[0]&.to_s(:date_consec) == value[1]&.to_s(:date_consec) && plan_time.include?(key)
        value = [ value[0]&.to_s(:date_to_sec), value[1]&.to_s(:date_to_sec) ]
      end
      log[:before_change_value], log[:after_change_value] = value

    elsif ::TicketOperateLog::BELONGS_TO.include?(key)
      change_type = ::TicketOperateLog.klass_base(key)
      value_base  = ::TicketOperateLog.value_base(change_type)

      log[:before_change_id], log[:after_change_id] = value
      log[:change_type] = change_type

      if OperateLog::NOT_SET.exclude?(log[:before_change_id])
        log[:before_change_value] = change_type.constantize.find(log[:before_change_id]).send(value_base)
      end
      if OperateLog::NOT_SET.exclude?(log[:after_change_id])
        log[:after_change_value] = change_type.constantize.find(log[:after_change_id]).send(value_base)
      end
    end

    state_type_name = key == 'description' ? 'change_description' : nil
    state_type_name ||= OperateLog::NOT_SET.include?(log[:before_change_value]) ? "setting_#{key}" : "change_#{key}"
    log[:state_type] = ::TicketOperateLog::STATE_TYPE[state_type_name.to_sym]

    if through_obj.present?
      attach_through_object(log, through_obj)
    elsif log[:change_type] == 'TicketState' && is_closed? && close_by.present?
      attach_close_by_object(log)
    end

    log
  end

  def attach_through_object(log, through_obj)
    log[:through_type]  = through_obj.class.name
    log[:through_value] = through_obj.send(::TicketOperateLog.value_base(log[:through_type]))
    log[:through_id]    = through_obj.id
    log[:user_id]       = through_obj.author_id if through_obj.is_a?(PullRequest)
  end

  def attach_close_by_object(log)
    if close_by.is_a?(String)
      log[:through_type]  = 'Commit'
      log[:through_value] = close_by
    else
      log[:through_id]    = close_by.id
      log[:through_type]  = close_by.class.name
      log[:through_value] = close_by.send(::TicketOperateLog.value_base(log[:through_type]))
      log[:user_id]       = close_by.author_id if close_by.is_a?(PullRequest)
    end
  end
end
