# == Schema Information
#
# Table name: ticket_state_sets
#
#  id            :bigint(8)        not null, primary key
#  is_system     :boolean          default(FALSE), not null
#  name          :string(64)
#  name_i18n_key :string(128)
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  team_id       :integer
#
# Indexes
#
#  idx_state_sets_system_key  (name_i18n_key) UNIQUE WHERE (team_id IS NULL)
#  idx_state_sets_team_id     (team_id)
#  idx_state_sets_team_name   (team_id,name) UNIQUE WHERE (team_id IS NOT NULL)
#
class TicketStateSet < ActiveRecord::Base
  KANBAN_I18N_KEY = 'ticket_state_presets.kanban'
  SCRUM_I18N_KEY  = 'ticket_state_presets.scrum'
  LINEAR_I18N_KEY = 'ticket_state_presets.linear'
  # Hidden set of the global repo_issue type (personal-repo issues): never a
  # team preset, never copied or editable
  REPO_ISSUE_I18N_KEY = 'ticket_state_presets.repo_issue'

  SYSTEM_I18N_KEYS = [ KANBAN_I18N_KEY, SCRUM_I18N_KEY, LINEAR_I18N_KEY, REPO_ISSUE_I18N_KEY ].freeze

  belongs_to :team, optional: true
  has_many :ticket_states, -> { order(:serial, :id) }, dependent: :destroy

  has_many :ticket_types

  validates :name, presence: true, unless: :is_system?
  validates :name_i18n_key, presence: true, if: :is_system?
  validates :name_i18n_key, inclusion: { in: SYSTEM_I18N_KEYS }, if: :is_system?
  validates :name, uniqueness: { scope: :team_id, allow_nil: true }, if: -> { team_id.present? }
  validates :name_i18n_key, uniqueness: true, if: -> { team_id.blank? && is_system? }
  validates :name_i18n_key, uniqueness: { scope: :team_id }, if: -> { team_id.present? && is_system? }

  # Global template rows (team_id IS NULL) — the copy source for new teams and
  # the data source for presentational APIs that describe presets in the
  # abstract, not tied to any one team.
  # Excludes the hidden repo_issue set.
  scope :system, -> { where(team_id: nil, is_system: true).where.not(name_i18n_key: REPO_ISSUE_I18N_KEY).order(:id) }
  # Chain off a team's own `ticket_state_sets` association to get just its
  # system-preset copies, each independently enabled/disabled.
  scope :system_copies, -> { where(is_system: true).order(:id) }
  # Standalone lookup of a specific team's system-preset copies.
  scope :team_system, ->(team) { where(team_id: team.id).system_copies }
  scope :custom, -> { where(is_system: false).where.not(team_id: nil).order(:id) }

  before_destroy :guard_system

  def entry_state(phase) = ticket_states.find { |state| state.phase == phase }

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
