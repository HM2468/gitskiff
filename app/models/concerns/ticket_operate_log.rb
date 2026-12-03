# frozen_string_literal: true

module TicketOperateLog
  extend ActiveSupport::Concern

  # Compatibility shims (used by helpers / legacy call-sites)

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
    setting_customize_value:      AC::TICKET_SET_CUSTOM_VALUE,
    change_customize_value:       AC::TICKET_CHANGE_CUSTOM_VALUE,
    add_customize_option:         AC::TICKET_ADD_CUSTOM_OPTION,
    remove_customize_option:      AC::TICKET_REMOVE_CUSTOM_OPTION,
    change_customize_multiline:   AC::TICKET_CHANGE_CUSTOM_MULTILINE,
    copy_ticket:                  AC::TICKET_COPY,
    ticket_copied:                AC::TICKET_COPIED,
    create:                       AC::TICKET_CREATE,
    link_kb_doc:                  AC::TICKET_LINK_KB_DOC,
    unlink_kb_doc:                AC::TICKET_UNLINK_KB_DOC,
    chlink_ticket:                AC::TICKET_CHANGE_LINK_TICKET
  }.freeze

  ATTRIBUTES    = %w[top_level branch plan_started_at deadline started_at finished_at
                     title description].freeze
  BELONGS_TO    = %w[assignee_id state_id type_id repo_id parent_id sprint_id priority_id].freeze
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
    when 'TicketState'        then :to_text
    else                           :title
    end
  end

  def self.klass_base(change_key)
    case change_key
    when 'parent_id'   then 'Ticket'
    when 'assignee_id' then 'User'
    when 'priority_id' then 'TicketPriority'
    when 'state_id'    then 'TicketState'
    when 'type_id'     then 'TicketType'
    else change_key.chomp('_id').camelize
    end
  end

  # Callbacks

  included do
    after_save :write_operate_logs
  end

  module ClassMethods
    def add_operate_log_with(tickets, through_obj = nil)
      OperateLogs::Writers.from_changes_for(tickets, through: through_obj)
    end
  end

  def add_operate_log_with(through_obj = nil)
    OperateLogs::Writers.from_changes(self, user: updated_by, through: through_obj)
  end

  private

  # The only writer of a save's change logs. skip_notify skips them, never the
  # creation one: every ticket's activity starts with who created it and when
  def write_operate_logs
    return if skip_notify && !saved_change_to_id?

    OperateLogs::Writers.from_changes(self, user: updated_by, through: updated_through_object)
  end
end
