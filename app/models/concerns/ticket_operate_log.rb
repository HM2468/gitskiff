# frozen_string_literal: true

module TicketOperateLog
  extend ActiveSupport::Concern

  # ── Compatibility shims (used by helpers / legacy call-sites) ──────────────

  # Build a STATE_TYPE hash from ActionCode constants so existing helper
  # references (TicketOperateLog::STATE_TYPE[:add_label] etc.) keep working.
  AC = OperateLogs::ActionCode

  STATE_TYPE = {
    setting_top_level:            AC::TICKET_SET_TOP_LEVEL,
    change_top_level:             AC::TICKET_CHANGE_TOP_LEVEL,
    setting_priority:             AC::TICKET_SET_PRIORITY,
    change_priority:              AC::TICKET_CHANGE_PRIORITY,
    setting_branch:               AC::TICKET_SET_BRANCH,
    change_branch:                AC::TICKET_CHANGE_BRANCH,
    setting_plan_started_at:      AC::TICKET_SET_PLAN_STARTED_AT,
    change_plan_started_at:       AC::TICKET_CHANGE_PLAN_STARTED_AT,
    setting_deadline:             AC::TICKET_SET_DEADLINE,
    change_deadline:              AC::TICKET_CHANGE_DEADLINE,
    change_title:                 AC::TICKET_CHANGE_TITLE,
    change_description:           AC::TICKET_CHANGE_DESCRIPTION,
    setting_started_at:           AC::TICKET_SET_STARTED_AT,
    change_started_at:            AC::TICKET_CHANGE_STARTED_AT,
    setting_finished_at:          AC::TICKET_SET_FINISHED_AT,
    change_finished_at:           AC::TICKET_CHANGE_FINISHED_AT,
    setting_assignee_id:          AC::TICKET_SET_ASSIGNEE,
    change_assignee_id:           AC::TICKET_CHANGE_ASSIGNEE,
    change_state_id:              AC::TICKET_CHANGE_STATE,
    change_type_id:               AC::TICKET_CHANGE_TYPE,
    setting_repo_id:              AC::TICKET_SET_REPO,
    change_repo_id:               AC::TICKET_CHANGE_REPO,
    setting_sprint_id:            AC::TICKET_SET_SPRINT,
    change_sprint_id:             AC::TICKET_CHANGE_SPRINT,
    add_label:                    AC::TICKET_ADD_LABEL,
    remove_label:                 AC::TICKET_REMOVE_LABEL,
    link_pull_request:            AC::TICKET_LINK_PR,
    unlink_pull_request:          AC::TICKET_UNLINK_PR,
    assign_collaborator:          AC::TICKET_ADD_COLLABORATOR,
    unassign_collaborator:        AC::TICKET_REMOVE_COLLABORATOR,
    link_commit:                  AC::TICKET_LINK_COMMIT,
    link_ticket:                  AC::TICKET_LINK_TICKET,
    unlink_ticket:                AC::TICKET_UNLINK_TICKET,
    upload_attach_file:           AC::TICKET_UPLOAD_ATTACH,
    delete_attach_file:           AC::TICKET_DELETE_ATTACH,
    setting_parent_id:            AC::TICKET_SET_PARENT,
    change_parent_id:             AC::TICKET_CHANGE_PARENT,
    setting_duration:             AC::TICKET_SET_ESTIMATED_DURATION,
    change_duration:              AC::TICKET_CHANGE_ESTIMATED_DURATION,
    change_security_hole:         AC::TICKET_CHANGE_SECURITY_HOLE,
    setting_customize_value:      AC::TICKET_SET_CUSTOM_VALUE,
    change_customize_value:       AC::TICKET_CHANGE_CUSTOM_VALUE,
    add_customize_option:         AC::TICKET_ADD_CUSTOM_OPTION,
    remove_customize_option:      AC::TICKET_REMOVE_CUSTOM_OPTION,
    change_customize_multiline:   AC::TICKET_CHANGE_CUSTOM_MULTILINE,
    copy_ticket:                  AC::TICKET_COPY,
    ticket_copied:                AC::TICKET_COPIED,
    create:                       AC::TICKET_CREATE,
    setting_left_duration:        AC::TICKET_SET_LEFT_DURATION,
    setting_registered_duration:  AC::TICKET_SET_REGISTERED_DURATION,
    setting_estimated_duration:   AC::TICKET_SET_ESTIMATED_DURATION,
    change_left_duration:         AC::TICKET_CHANGE_LEFT_DURATION,
    change_registered_duration:   AC::TICKET_CHANGE_REGISTERED_DURATION,
    change_estimated_duration:    AC::TICKET_CHANGE_ESTIMATED_DURATION,
    add_workload_duration:        AC::TICKET_ADD_WORKLOAD_DURATION,
    link_wiki_entry:              AC::TICKET_LINK_WIKI,
    unlink_wiki_entry:            AC::TICKET_UNLINK_WIKI,
    chlink_ticket:                AC::TICKET_CHLINK_TICKET,
  }.freeze

  ATTRIBUTES    = %w[top_level priority_id branch plan_started_at deadline started_at finished_at
                     title description security_hole registered_duration left_duration
                     estimated_duration].freeze
  BELONGS_TO    = %w[assignee_id state_id type_id repo_id parent_id sprint_id].freeze
  MANY_TO_MANY  = %w[label pull_request collaborator commit ticket wiki_entry].freeze
  HAS_MANY      = %w[attach_file].freeze
  TICKET_FIELD  = (ATTRIBUTES + BELONGS_TO).freeze
  STATE_TYPE_HIDE = [
    AC::TICKET_CHANGE_TITLE,
    AC::TICKET_CHANGE_DESCRIPTION,
    AC::TICKET_CHANGE_CUSTOM_MULTILINE
  ].freeze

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
    when 'parent_id'   then 'Ticket'
    when 'assignee_id' then 'User'
    else change_key.chomp('_id').camelize
    end
  end

  # ── Callbacks ───────────────────────────────────────────────────────────────

  included do
    after_save :write_operate_logs
  end

  module ClassMethods
    def add_operate_log_with(tickets, through_obj = nil)
      tickets.each do |ticket|
        next if ticket.skip_notify
        OperateLogs::Writers::TicketWriter.from_changes(ticket, user: ticket.updated_by, through: through_obj)
      end
    end
  end

  # Kept for call-sites that still invoke the old interface directly.
  def add_operate_log_with(through_obj = nil)
    OperateLogs::Writers::TicketWriter.from_changes(self, user: updated_by, through: through_obj)
  end

  private

  def write_operate_logs
    return if skip_notify
    OperateLogs::Writers::TicketWriter.from_changes(self, user: updated_by)
  end
end
