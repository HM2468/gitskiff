# encoding: utf-8

# == Schema Information
#
# Table name: labels(Labels)
#
#  id          :integer          not null, primary key
#  color       :string(191)      not null
#  description :string(191)
#  name        :string(191)      not null
#  serial      :integer          default(0)
#  created_at  :datetime
#  updated_at  :datetime
#  repo_id     :integer          default(0), not null
#  team_id     :integer          default(0), not null
#
# Indexes
#
#  index_labels_on_repo_id_and_description  (repo_id,description)
#  index_labels_on_repo_id_and_name         (repo_id,name)
#  index_labels_on_team_id_and_description  (team_id,description)
#  index_labels_on_team_id_and_name         (team_id,name)
#

class Label < ActiveRecord::Base
  attr_accessor :updated_by_id

  has_many :label_ticket_refs # dependent destory in after_destory of LabelObserver
  has_many :tickets, through: :label_ticket_refs, class_name: 'Ticket', source: :ticket

  has_many :label_pull_request_refs, dependent: :destroy
  has_many :pull_requests, through: :label_pull_request_refs, class_name: 'PullRequest', source: :pull_request
  has_many :migrate_ticket_settings, foreign_key: 'source_label_id'

  belongs_to :repo
  belongs_to :team

  validates :name, presence: true,
            format: { with: Gitskiff::Regex.label_name_regex,
                      message: :label_name_format }
  validates :name, uniqueness: { scope: :team_id }, if: :in_team?
  validates :name, uniqueness: { scope: :repo_id }, unless: :in_team?
  validates :color, presence: true,
            format: { with: Gitskiff::Regex.label_color_regex,
                      message: :label_color_format }

  DEFAULT_LABEL = {
      LABEL_BUG: { name: 'bug', color: 'DB2828' },
      LABEL_ENHANCEMENT: { name: 'enhancement', color: 'F2711C' },
      LABEL_FEATURE: { name: 'feature', color: 'B5CC18' },
      LABEL_DUPLICATE: { name: 'duplicate', color: '767676' },
      LABEL_INVALID: { name: 'invalid', color: '1B1C1D' },
      LABEL_QUESTION: { name: 'question', color: '00B5AD' },
      LABEL_WONTFIX: { name: 'wontfix', color: '6435C9' }
  }

  before_validation :init_attributes_value
  after_destroy :on_label_destroy
  after_commit :on_label_commit

  def saved?
    id && persisted?
  end

  def in_team?
    team_id > 0
  end

  def self.fuzzy_search(key)
    key = key.to_s.strip
    where('"labels".name LIKE :key OR "labels".description LIKE :key', key: "%#{key}%")
  end

  private

  def init_attributes_value
    self.color = '%06x' % (rand * 0xffffff) if color.blank?
    self.description = description&.strip_emoji
  end

  def on_label_destroy
    create_operate_logs_for_tickets
    LabelTicketRef.where(label_id: id).delete_all
  end

  def on_label_commit
    if transaction_include_any_action?([ :update ])
      if previous_changes.has_key?(:name)
        label_ticket_record(TicketChangeRecord::UPDATE_RECORD)
      end
    elsif transaction_include_any_action?([ :destroy ])
      label_ticket_record(TicketChangeRecord::UPDATE_RECORD)
    end
  end

  def create_operate_logs_for_tickets
    return if tickets.blank?

    log = {
      target_type: 'Ticket',
      change_type: self.class.name,
      after_change_id: id,
      after_change_value: name,
      state_type: TicketOperateLog::STATE_TYPE[:remove_label]
    }

    logs = []
    tickets.each do |ticket|
      log_params = {}.merge(log)
      log_params[:target_id] = ticket.id
      log_params[:user_id] = updated_by_id || ticket.updated_by_id
      logs << log_params
    end
    OperateLog.batch_insert(logs)
  end

  def label_ticket_record(action)
    ids = tickets.pluck(:id)
    if ids.present?
      ids.each do |ticket_id|
        TicketChangeRecord.create(action:, ticket_id:)
      end
    end
  end
end
