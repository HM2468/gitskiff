# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_priority_sets
#
#  id            :bigint(8)        not null, primary key
#  is_system     :boolean          default(FALSE), not null
#  name          :string
#  name_i18n_key :string(128)
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  team_id       :integer
#
# Indexes
#
#  idx_tps_system_i18n_key  (name_i18n_key) UNIQUE WHERE (team_id IS NULL)
#  idx_tps_team             (team_id)
#  idx_tps_team_name        (team_id,name) UNIQUE WHERE (team_id IS NOT NULL)
#
class TicketPrioritySet < ActiveRecord::Base
  SYSTEM_I18N_KEYS = %w[
    ticket_priority_presets.severity
    ticket_priority_presets.p_level
    ticket_priority_presets.urgency
    ticket_priority_presets.repo_issue
  ].freeze
  URGENCY_I18N_KEY = 'ticket_priority_presets.urgency'
  # Hidden set of the global repo_issue type (personal-repo issues): never a
  # team preset, never selectable or editable
  REPO_ISSUE_I18N_KEY = 'ticket_priority_presets.repo_issue'

  belongs_to :team, optional: true
  has_many :ticket_priorities, -> { order(:level) }, dependent: :destroy, inverse_of: :ticket_priority_set

  validates :name, presence: true, unless: :is_system?
  validates :name_i18n_key, presence: true, if: :is_system?
  validates :name_i18n_key, inclusion: { in: SYSTEM_I18N_KEYS }, if: :is_system?
  validates :name, uniqueness: { scope: :team_id }, if: -> { team_id.present? }
  validates :name_i18n_key, uniqueness: true, if: -> { team_id.blank? && is_system? }

  # Team-selectable presets: excludes the hidden repo_issue set
  scope :presets, -> { where(team_id: nil).where.not(name_i18n_key: REPO_ISSUE_I18N_KEY) }
  scope :system, -> { presets.where(is_system: true).order(:id) }
  scope :custom, -> { where(is_system: false).where.not(team_id: nil).order(:id) }

  before_destroy :guard_system

  def system?
    is_system?
  end

  def custom?
    !is_system?
  end

  def display_name(locale = I18n.locale)
    return I18n.t(name_i18n_key, locale:) if is_system? && name_i18n_key.present?

    name
  end

  def key
    name_i18n_key.to_s.split('.').last
  end

  private

  def guard_system
    throw(:abort) if is_system?
  end
end
