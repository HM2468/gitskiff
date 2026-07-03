# frozen_string_literal: true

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

  DEFAULT_LABELS = [
    { name: 'bug',         color: 'DB2828' },
    { name: 'enhancement', color: 'F2711C' },
    { name: 'feature',     color: 'B5CC18' },
    { name: 'duplicate',   color: '767676' },
    { name: 'invalid',     color: '1B1C1D' },
    { name: 'question',    color: '00B5AD' },
    { name: 'wontfix',     color: '6435C9' }
  ].freeze

  belongs_to :repo, optional: true
  belongs_to :team, optional: true

  has_many :label_ticket_refs,       dependent: :delete_all
  has_many :tickets,                 through: :label_ticket_refs, class_name: 'Ticket', source: :ticket
  has_many :label_pull_request_refs, dependent: :destroy
  has_many :pull_requests,           through: :label_pull_request_refs, class_name: 'PullRequest', source: :pull_request

  validates :name, presence: true,
            format: { with: Gitskiff::Regex.label_name_regex, message: :label_name_format }
  validates :name, uniqueness: { scope: :team_id }, if: :in_team?
  validates :name, uniqueness: { scope: :repo_id }, unless: :in_team?
  validates :color, presence: true,
            format: { with: Gitskiff::Regex.label_color_regex, message: :label_color_format }

  before_validation :normalize_attributes
  after_destroy     :create_operate_logs_for_tickets

  def in_team?
    team_id.to_i > 0
  end

  def self.fuzzy_search(key)
    key = key.to_s.strip
    where('"labels".name LIKE :key OR "labels".description LIKE :key', key: "%#{key}%")
  end

  private

  def normalize_attributes
    self.color       = format('%06x', rand * 0xffffff) if color.blank?
    self.description = description&.strip_emoji
  end

  def create_operate_logs_for_tickets
    return if tickets.blank?

    rows = tickets.map do |ticket|
      actor_id = updated_by_id || ticket.updated_by_id
      {
        target_type:       'Ticket',
        target_id:         ticket.id,
        change_type:       self.class.name,
        after_change_id:   id,
        after_change_value: name,
        state_type:        OperateLogs::ActionCode::TICKET_REMOVE_LABEL,
        user_id:           actor_id,
        created_at:        Time.current,
        updated_at:        Time.current
      }
    end
    OperateLogs::Writers::BaseWriter.bulk_write(rows.map { |r| OperateLog.new(r) })
  end
end
