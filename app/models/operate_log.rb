# == Schema Information
#
# Table name: operate_logs(Operation logs)
#
#  id                  :integer          not null, primary key
#  after_change_value  :text
#  before_change_value :text
#  change_type         :string(60)
#  comment             :string(191)
#  metadata            :jsonb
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
#  idx_operate_logs_metadata                               (metadata) USING gin
#  idx_operate_logs_state_type                             (state_type)
#  idx_operate_logs_user_id_created_at                     (user_id,created_at)
#  index_operate_logs_on_target_id_and_target_type_and_id  (target_id,target_type,id)
#  index_operate_logs_on_ticket_field_id                   (ticket_field_id)
#

class OperateLog < ActiveRecord::Base
  include PunditCan

  AC = OperateLogs::ActionCode

  validates :state_type, presence: true

  belongs_to :target, polymorphic: true
  belongs_to :operated_by, polymorphic: true
  belongs_to :before_change, polymorphic: true, foreign_type: :change_type, foreign_key: :before_change_id
  belongs_to :after_change, polymorphic: true, foreign_type: :change_type, foreign_key: :after_change_id
  belongs_to :through, polymorphic: true
  belongs_to :user
  after_commit :expired_collaborators_cache
  after_commit :create_pr_conversation, on: :create, if: -> { target_type == 'PullRequest' }

  scope :latest, -> { order('id desc') }
  scope :pass_review, -> { where(state_type: [ AC::PR_CHECK_PASS, AC::PR_FORCE_CHECK_PASS ]) }
  scope :merged_pr,   -> { where(state_type: AC::PR_MERGE) }

  SEED_AND_CUSTOM_DATA_TABLES = %w[TicketType TicketState]

  # String identifiers still used in create_operation_log dispatch and helpers.
  PUSH                     = 'push_code'.freeze
  FORCE_PUSH               = 'force_push_code'.freeze
  MERGED_ACTION            = 'merged_pr'.freeze
  REOPENED_ACTION          = 'reopened_pr'.freeze
  CHANGE_TARGET_BRANCH_STR = 'change_target_branch'.freeze

  NOT_SET = [ 0, nil ].freeze

  # ── Compatibility aliases (legacy code paths / helpers) ───────────────────
  # Map old integer constants to new ActionCode values so existing helpers and
  # WHERE clauses keep working without code changes on their end.
  RECOVER_TICKET    = AC::TICKET_RECOVER
  MOVE_TO_TRASH     = AC::TICKET_MOVE_TO_TRASH
  MIGRATE_TICKET    = AC::TICKET_MIGRATE

  # Ticket aliases used in ticket_helper.rb (old path display)
  CREATE            = AC::TICKET_CREATE
  UPDATE            = 102  # no direct new equivalent, kept for helper compat
  DESTROY           = AC::TICKET_DESTROY
  ASSIGN            = AC::TICKET_SET_ASSIGNEE
  UNASSIGN          = AC::TICKET_REMOVE_COLLABORATOR
  CLOSE             = AC::TICKET_MOVE_TO_TRASH
  REOPEN            = AC::TICKET_RECOVER
  START             = 203
  APPROVE           = 204
  ADD_COLLABORATOR  = AC::TICKET_ADD_COLLABORATOR
  REMOVE_COLLABORATOR = AC::TICKET_REMOVE_COLLABORATOR
  LINK_PR           = AC::TICKET_LINK_PR
  UNLINK_PR         = AC::TICKET_UNLINK_PR
  SET_DEADLINE      = AC::TICKET_SET_DEADLINE
  ADD_LABEL         = AC::TICKET_ADD_LABEL
  REMOVE_LABEL      = AC::TICKET_REMOVE_LABEL
  CLOSE_BY_PR       = AC::TICKET_LINK_PR
  CLOSE_BY_COMMIT   = AC::TICKET_LINK_COMMIT
  SET_START_TIME    = AC::TICKET_SET_STARTED_AT
  PIN_TICKET        = AC::TICKET_SET_TOP_LEVEL
  CHANGE_PRIORITY   = AC::TICKET_CHANGE_PRIORITY
  LINK_BRANCH       = AC::TICKET_SET_BRANCH
  CHANGE_REPO       = AC::TICKET_CHANGE_REPO
  CHANGE_TICKET_TYPE  = AC::TICKET_CHANGE_TYPE
  LINK_TO_COMMIT    = AC::TICKET_LINK_COMMIT
  CHANGE_TICKET_STATE = AC::TICKET_CHANGE_STATE
  UPDATE_TITLE      = AC::TICKET_CHANGE_TITLE

  # PR aliases used in pull_request_helper.rb
  SET_ASSIGNEE      = AC::PR_SET_ASSIGNEE
  UNSET_ASSIGNEE    = AC::PR_UNSET_ASSIGNEE
  SET_TESTER        = AC::PR_SET_TESTER
  UNSET_TESTER      = AC::PR_UNSET_TESTER
  CHECK_PASS        = AC::PR_CHECK_PASS
  TEST_PASS         = AC::PR_TEST_PASS
  MERGED_PR         = AC::PR_MERGE
  CLOSED_PR         = AC::PR_CLOSE
  UPDATE_BODY       = AC::PR_CHANGE_BODY
  PUSH_CODE         = AC::PR_PUSH_CODE
  FORCE_CHECK_PASS  = AC::PR_FORCE_CHECK_PASS
  FORCE_TEST_PASS   = AC::PR_FORCE_TEST_PASS
  FORCE_PUSH_CODE   = AC::PR_FORCE_PUSH_CODE
  RESET_ASSIGN_RESULT = AC::PR_RESET_ASSIGN_RESULT
  RESET_TEST_RESULT = AC::PR_RESET_TEST_RESULT
  LINK_TICKET       = AC::PR_LINK_TICKET
  UNLINK_TICKET     = AC::PR_UNLINK_TICKET
  REVIEW_RECHECK    = AC::PR_REVIEW_RECHECK
  SET_CODEOWNER     = AC::PR_SET_CODEOWNER
  UNSET_CODEOWNER   = AC::PR_UNSET_CODEOWNER
  SET_CODEOWNER_WITH_ASSIGN = AC::PR_SET_CODEOWNER_WITH_ASSIGN
  CHANGE_DRAFT      = AC::PR_CHANGE_DRAFT
  CANCEL_DRAFT      = AC::PR_CANCEL_DRAFT
  REOPENED_PR       = AC::PR_REOPEN
  ADD_BLOCK_PR      = AC::PR_ADD_BLOCK_PR
  REMOVE_BLOCK_PR   = AC::PR_REMOVE_BLOCK_PR
  CHANGE_TARGET_BRANCH = AC::PR_CHANGE_TARGET_BRANCH
  CHECK_OVER        = AC::PR_CHECK_OVER

  def can_read_link?(current_user)
    pr_link_codes   = [AC::TICKET_LINK_PR, AC::TICKET_UNLINK_PR]
    commit_codes    = [AC::TICKET_LINK_COMMIT]

    begin
      if pr_link_codes.include?(state_type) || change_type == 'PullRequest'
        repo = after_change.try(:repo)
      elsif commit_codes.include?(state_type) || change_type == 'Commit'
        # commit stored as "repo_id-sha" in after_change_value (legacy) or metadata
        sha_ref = metadata&.dig('commit_sha') || after_change_value.to_s
        return true unless sha_ref.include?('-')
        repo = Repo.find_by_id(sha_ref.split('-')[0])
      elsif through_type == 'PullRequest'
        repo = through.try(:repo)
      elsif through_type == 'Commit'
        commit_ref = metadata&.dig('commit_sha') || through_value.to_s
        repo = Repo.find_by_id(commit_ref.split('-')[0]) if commit_ref.include?('-')
      elsif change_type == 'Repo'
        return (NOT_SET.include?(before_change_value) || can_read_resource?(current_user, before_change)) &&
               (NOT_SET.include?(after_change_value)  || can_read_resource?(current_user, after_change))
      else
        return true
      end

      repo.present? ? can_read_resource?(current_user, repo) : true
    rescue StandardError => ex
      Gitskiff::AppLogger.info "OperateLog can_read_link? error: #{ex.message}"
      false
    end
  end

  def action_type
    name = AC.name_for(state_type)
    name&.sub(/_id$/, '') || TicketOperateLog::STATE_TYPE.key(state_type).to_s.sub('_id', '')
  end

  class << self
    # Kept for call-sites not yet migrated to PrWriter.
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
        log_keys = %i[target_id target_type state_type change_type user_id after_change_id
                      before_change_value before_change_id after_change_value
                      through_type through_id metadata ticket_field_id]
        logs = log_params.map do |log|
          log = log.select { |k, _| k.in?(log_keys) }
          Rails.cache.delete(CacheKey.ticket_collaborators(log[:target_id])) if log[:target_type] == 'Ticket'
          OperateLog.new(log)
        end
        OperateLog.import logs
      rescue StandardError => e
        Gitskiff::AppLogger.error("OperateLog.batch_insert error: #{e.message}")
      end
    end
  end

  private

  def create_pr_conversation
    PrConversation.create(
      pull_request_id: target_id,
      resource_object_id: id,
      resource_object_type: 'OperateLog',
      public_state: 1,
      created_at:,
      updated_at:
    )
  end

  def can_read_resource?(current_user, resource)
    return false if resource.blank?
    action = "read_#{resource.class.name.downcase}".to_sym
    can?(current_user, action, resource)
  end

  def expired_collaborators_cache
    Rails.cache.delete(CacheKey.ticket_collaborators(target_id)) if target_type == 'Ticket'
  end
end
