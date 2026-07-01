# frozen_string_literal: true

module TicketOperateLog
  extend ActiveSupport::Concern

  # ── Constants ──────────────────────────────────────────────────────────────

  STATE_TYPE = {
    setting_top_level:    1001, change_top_level:    1002,
    setting_priority:     1003, change_priority:     1004,
    setting_branch:       1005, change_branch:       1006,
    setting_plan_started_at: 1007, change_plan_started_at: 1008,
    setting_deadline:     1009, change_deadline:     1010,
    change_title:         1011, change_description:  1012,
    setting_started_at:   1013, change_started_at:   1014,
    setting_finished_at:  1015, change_finished_at:  1016,

    setting_assignee_id:  1101, change_assignee_id:  1102,
    change_state_id:      1105, change_type_id:      1106,
    setting_repo_id:      1107, change_repo_id:      1108,
    setting_sprint_id:    1111, change_sprint_id:    1112,

    add_label:            1201, remove_label:        1202,
    link_pull_request:    1203, unlink_pull_request: 1204,
    assign_collaborator:  1205, unassign_collaborator: 1206,
    link_commit:          1207,
    link_ticket:          1209, unlink_ticket:       1210,
    upload_attach_file:   1211, delete_attach_file:  1212,
    chlink_ticket:        1213,

    setting_parent_id:    1214, change_parent_id:    1215,
    setting_duration:     1216, change_duration:     1217,

    change_security_hole: 1218,

    setting_customize_value:     1219, change_customize_value:     1220,
    add_customize_option:        1221, remove_customize_option:    1222,
    change_customize_multiline:  1223,

    copy_ticket:          1224, ticket_copied:       1225,

    create:               1301,

    setting_left_duration:       1401, setting_registered_duration: 1402,
    setting_estimated_duration:  1403, change_left_duration:        1404,
    change_registered_duration:  1405, change_estimated_duration:   1406,
    add_workload_duration:       1407,

    link_wiki_entry:      1501, unlink_wiki_entry:   1502,

    create_version:       1601, update_version:      1602,
    voided_version:       1603, reset_version:       1604
  }.freeze

  ATTRIBUTES    = %w[top_level priority_id branch plan_started_at deadline started_at finished_at
                     title description security_hole registered_duration left_duration estimated_duration].freeze
  BELONGS_TO    = %w[assignee_id state_id type_id repo_id parent_id sprint_id].freeze
  MANY_TO_MANY  = %w[label pull_request collaborator commit ticket wiki_entry].freeze
  HAS_MANY      = %w[attach_file version].freeze
  TICKET_FIELD  = (ATTRIBUTES + BELONGS_TO).freeze
  STATE_TYPE_HIDE = [ STATE_TYPE[:change_title], STATE_TYPE[:change_description], STATE_TYPE[:change_customize_multiline] ].freeze

  def self.value_base(change_type)
    case change_type
    when 'User', 'AttachFile' then :name
    when 'Repo'               then :name_with_namespace
    when 'PullRequest'        then :iid
    when 'RuleRun'            then :operate_log_title
    when 'TicketState'        then :to_text
    else                           :title
    end
  end

  def self.klass_base(change_key)
    case change_key
    when 'parent_id'  then 'Ticket'
    when 'assignee_id' then 'User'
    else change_key.chomp('_id').camelize
    end
  end

  # ── Instance methods ───────────────────────────────────────────────────────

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
