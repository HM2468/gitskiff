# == Schema Information
#
# Table name: operate_logs(Operation logs)
#
#  id                  :integer          not null, primary key
#  after_change_value  :text
#  before_change_value :text
#  change_type         :string(60)
#  comment             :string(191)
#  operated_by_type    :string(60)
#  state_type          :integer
#  target_type         :string(60)
#  through_type        :string(60)
#  through_value       :text
#  created_at          :datetime
#  updated_at          :datetime
#  after_change_id     :integer
#  before_change_id    :integer
#  operated_by_id      :integer
#  target_id           :integer
#  through_id          :integer
#  ticket_field_id     :integer
#  user_id             :integer
#
# Indexes
#
#  index_operate_logs_on_target_id_and_target_type_and_id  (target_id,target_type,id)
#  index_operate_logs_on_ticket_field_id                   (ticket_field_id)
#

class OperateLog < ActiveRecord::Base
  include PunditCan
  include HasPrOperateLogConversation

  validates :state_type, presence: true

  belongs_to :target, polymorphic: true
  belongs_to :operated_by, polymorphic: true
  belongs_to :before_change, polymorphic: true, foreign_type: :change_type, foreign_key: :before_change_id
  belongs_to :after_change, polymorphic: true, foreign_type: :change_type, foreign_key: :after_change_id
  belongs_to :through, polymorphic: true
  belongs_to :user
  after_commit :expired_collaborators_cache

  scope :latest, -> { order('id desc') }
  scope :pass_review, -> { where(state_type: [ CHECK_PASS, FORCE_CHECK_PASS ]) }
  scope :merged_pr, -> { where(state_type: MERGED_PR) }

  SEED_AND_CUSTOM_DATA_TABLES = %w[TicketType TicketState]

  # String action identifiers used in PR operation log helpers
  PUSH                    = 'push_code'.freeze
  FORCE_PUSH              = 'force_push_code'.freeze
  MERGED_ACTION           = 'merged_pr'.freeze
  REOPENED_ACTION         = 'reopened_pr'.freeze
  CHANGE_TARGET_BRANCH_STR = 'change_target_branch'.freeze

  NOT_SET = [ 0, nil ].freeze

  # ── Ticket operation state_type codes ────────────────────────────────────
  # 1xx: generic CRUD on ticket
  CREATE       = 101
  UPDATE       = 102
  DESTROY      = 103
  ASSIGN       = 104
  UNASSIGN     = 105
  UPDATE_TITLE = 108

  # 2xx: ticket lifecycle transitions
  CLOSE   = 201
  REOPEN  = 202
  START   = 203
  APPROVE = 204

  # 3xx: ticket relation / attribute changes
  ADD_COLLABORATOR   = 301
  REMOVE_COLLABORATOR = 302
  LINK_PR            = 304
  UNLINK_PR          = 305
  SET_DEADLINE       = 308
  ADD_LABEL          = 309
  REMOVE_LABEL       = 310
  CLOSE_BY_PR        = 311
  CLOSE_BY_COMMIT    = 312
  SET_START_TIME     = 313
  PIN_TICKET         = 314
  CHANGE_PRIORITY    = 315
  LINK_BRANCH        = 316
  CHANGE_REPO        = 317
  CHANGE_TICKET_TYPE  = 318
  LINK_TO_COMMIT     = 319
  CHANGE_TICKET_STATE = 320
  MIGRATE_TICKET     = 321
  MOVE_TO_TRASH      = 322
  RECOVER_TICKET     = 323

  # 4xx: pull request operation log codes
  SET_ASSIGNEE            = 401
  UNSET_ASSIGNEE          = 402
  SET_TESTER              = 403
  UNSET_TESTER            = 404
  CHECK_PASS              = 405
  TEST_PASS               = 406
  MERGED_PR               = 407
  CLOSED_PR               = 408
  UPDATE_BODY             = 409
  PUSH_CODE               = 410
  FORCE_CHECK_PASS        = 411
  FORCE_TEST_PASS         = 412
  FORCE_PUSH_CODE         = 413
  RESET_ASSIGN_RESULT     = 414
  RESET_TEST_RESULT       = 415
  SET_API_REVIEWER        = 416
  UNSET_API_REVIEWER      = 417
  API_REVIEW_PASS         = 418
  FORCE_API_REVIEW_PASS   = 419
  RESET_API_REVIEW_RESULT = 420
  LINK_TICKET             = 421
  UNLINK_TICKET           = 422
  REVIEW_RECHECK          = 423
  SET_CODEOWNER           = 424
  UNSET_CODEOWNER         = 425
  SET_CODEOWNER_WITH_ASSIGN = 426
  CHANGE_DRAFT            = 427
  CANCEL_DRAFT            = 428
  REOPENED_PR             = 429
  ADD_BLOCK_PR            = 430
  REMOVE_BLOCK_PR         = 431
  CHANGE_TARGET_BRANCH    = 434
  CHECK_OVER              = 435

  # 5xx: ticket version codes (kept for historical log display only)
  CREATE_VERSION = 501
  VOIED_VERSIOH  = 502   # legacy typo kept for DB record compatibility
  RESET_VERSION  = 503
  UPDATE_VERSION = 504

  # Reverse lookup: state_type integer → canonical constant name (lowercase).
  # Uses canonical names only; legacy aliases are excluded.
  STATE_TYPE_NAME = {
    CREATE => 'create', UPDATE => 'update', DESTROY => 'destroy',
    ASSIGN => 'assign', UNASSIGN => 'unassign', UPDATE_TITLE => 'update_title',
    CLOSE => 'close', REOPEN => 'reopen', START => 'start', APPROVE => 'approve',
    ADD_COLLABORATOR => 'add_collaborator', REMOVE_COLLABORATOR => 'remove_collaborator',
    LINK_PR => 'link_pr', UNLINK_PR => 'unlink_pr',
    SET_DEADLINE => 'set_deadline', ADD_LABEL => 'add_label', REMOVE_LABEL => 'remove_label',
    CLOSE_BY_PR => 'close_by_pr', CLOSE_BY_COMMIT => 'close_by_commit',
    SET_START_TIME => 'set_start_time', PIN_TICKET => 'pin_ticket',
    CHANGE_PRIORITY => 'change_priority', LINK_BRANCH => 'link_branch',
    CHANGE_REPO => 'change_repo', CHANGE_TICKET_TYPE => 'change_ticket_type',
    LINK_TO_COMMIT => 'link_to_commit', CHANGE_TICKET_STATE => 'change_ticket_state',
    MIGRATE_TICKET => 'migrate_ticket', MOVE_TO_TRASH => 'move_to_trash',
    RECOVER_TICKET => 'recover_ticket',
    SET_ASSIGNEE => 'set_assignee', UNSET_ASSIGNEE => 'unset_assignee',
    SET_TESTER => 'set_tester', UNSET_TESTER => 'unset_tester',
    CHECK_PASS => 'check_pass', TEST_PASS => 'test_pass',
    MERGED_PR => 'merged_pr', CLOSED_PR => 'closed_pr',
    UPDATE_BODY => 'update_body', PUSH_CODE => 'push_code',
    FORCE_CHECK_PASS => 'force_check_pass', FORCE_TEST_PASS => 'force_test_pass',
    FORCE_PUSH_CODE => 'force_push_code',
    RESET_ASSIGN_RESULT => 'reset_assign_result', RESET_TEST_RESULT => 'reset_test_result',
    SET_API_REVIEWER => 'set_api_reviewer', UNSET_API_REVIEWER => 'unset_api_reviewer',
    API_REVIEW_PASS => 'api_review_pass', FORCE_API_REVIEW_PASS => 'force_api_review_pass',
    RESET_API_REVIEW_RESULT => 'reset_api_review_result',
    LINK_TICKET => 'link_ticket', UNLINK_TICKET => 'unlink_ticket',
    REVIEW_RECHECK => 'review_recheck',
    SET_CODEOWNER => 'set_codeowner', UNSET_CODEOWNER => 'unset_codeowner',
    SET_CODEOWNER_WITH_ASSIGN => 'set_codeowner_with_assign',
    CHANGE_DRAFT => 'change_draft', CANCEL_DRAFT => 'cancel_draft',
    REOPENED_PR => 'reopened_pr', ADD_BLOCK_PR => 'add_block_pr',
    REMOVE_BLOCK_PR => 'remove_block_pr',
    CHANGE_TARGET_BRANCH => 'change_target_branch', CHECK_OVER => 'check_over',
    CREATE_VERSION => 'create_version', VOIED_VERSIOH => 'voided_version',
    RESET_VERSION => 'reset_version', UPDATE_VERSION => 'update_version'
  }.freeze

  def can_read_link?(current_user)
    begin
      if [ CLOSE_BY_PR, LINK_PR, UNLINK_PR ].include?(state_type) || change_type == 'PullRequest'
        repo = after_change.try(:repo)
      elsif [ CLOSE_BY_COMMIT, LINK_TO_COMMIT ].include?(state_type) || change_type == 'Commit'
        return true unless after_change_value.include?('-')
        repo = Repo.find_by_id(after_change_value.split('-')[0])
      elsif through_type == 'PullRequest'
        repo = through.try(:repo)
      elsif through_type == 'Commit'
        repo = Repo.find_by_id(through_value.split('-')[0])
      elsif %w[Repo].include?(change_type)
        return (NOT_SET.include?(before_change_value) || can_read_resource?(current_user, before_change)) &&
          (NOT_SET.include?(after_change_value) || can_read_resource?(current_user, after_change))
      else
        return true
      end

      can_read_resource?(current_user, repo) if repo.present?
    rescue Exception => ex
      Gitskiff::AppLogger.info "OperateLog can_read_link? error: #{ex.message}"
      false
    end
  end

  def action_type
    type = TicketOperateLog::STATE_TYPE.key(self.state_type).to_s.sub('_id', '')
    return type if type.present?

    case self.state_type
    when ASSIGN, SET_ASSIGNEE    then 'set_assignee'
    when UNASSIGN, UNSET_ASSIGNEE then 'unset_assignee'
    when UPDATE_BODY             then 'update_description'
    else STATE_TYPE_NAME.fetch(self.state_type, '')
    end
  end

  class << self
    def create_operation_log(target, user_id, operated_by, comment, state_type)
      operated_by_id = operated_by.class.name == 'Commit' ? operated_by.sha : operated_by.try(:id)
      params = {
        target_id:        target.id,
        target_type:      target.class.name,
        user_id:,
        operated_by_id:,
        operated_by_type: operated_by.present? ? operated_by.class.name : nil,
        comment:,
        state_type:
      }

      # ActiveRecord::Base.connection.begin_db_transaction
      OperateLog.create(params)
      # ActiveRecord::Base.connection.commit_db_transaction
    end

    def batch_insert(log_params = [])
      return if log_params.blank?
      begin
        logs = []
        log_keys = %i[target_id target_type state_type change_type user_id after_change_id before_change_value before_change_id after_change_value through_type through_id through_value]
        log_params.map do |log|
          log = log.select { |k, v| k.in?(log_keys) }
          Rails.cache.delete(CacheKey.own_other_collaborators(log[:target_id])) if log[:target_type] == 'Ticket'
          logs << OperateLog.new(log)
        end
        OperateLog.import logs
      rescue Exception => e
        Gitskiff::AppLogger.error("class:#{self.class}, err message = #{e.message}")
      end
    end
  end

  private

  def can_read_resource?(current_user, resource)
    return false if resource.blank?
    action = "read_#{resource.class.name.downcase}".to_sym
    can?(current_user, action, resource)
  end

  def expired_collaborators_cache
    Rails.cache.delete(CacheKey.own_other_collaborators(target_id)) if target_type == 'Ticket'
  end
end
