class TicketStateSet < ActiveRecord::Base
  SYSTEM_I18N_KEYS = %w[
    ticket_state_presets.kanban
    ticket_state_presets.scrum
    ticket_state_presets.linear
  ].freeze

  belongs_to :team, optional: true
  has_many :ticket_states, -> { order(:serial) }, dependent: :destroy
  has_many :ticket_field_sets

  validates :name, presence: true, unless: :is_system?
  validates :name_i18n_key, presence: true, if: :is_system?
  validates :name_i18n_key, inclusion: { in: SYSTEM_I18N_KEYS }, if: :is_system?
  validates :name, uniqueness: { scope: :team_id }, if: -> { team_id.present? }
  validates :name_i18n_key, uniqueness: true, if: -> { team_id.blank? && is_system? }

  scope :system, -> { where(team_id: nil, is_system: true).order(:id) }
  scope :custom, -> { where(is_system: false).where.not(team_id: nil).order(:id) }

  before_destroy :guard_system

  def display_name(locale = I18n.locale)
    return I18n.t(name_i18n_key, locale:) if is_system? && name_i18n_key.present?
    name
  end

  private

  def guard_system
    throw(:abort) if is_system?
  end
end
