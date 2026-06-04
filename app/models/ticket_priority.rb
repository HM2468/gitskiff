class TicketPriority < ActiveRecord::Base
  include Ticktable::Constants

  belongs_to :team, optional: true

  validates :level, presence: true, inclusion: { in: PRIORITY_LEVELS }
  validates :color, presence: true
  validate  :name_xor_i18n_key

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_preset, ->(p) { where(preset: p, team_id: nil).order(:level) }
  scope :for_team,   ->(t) { where(team_id: t, preset: PRIORITY_CUSTOM).order(:level) }

  def display_name(locale = I18n.locale)
    return name if name.present?
    I18n.t(name_i18n_key, locale: locale) if name_i18n_key.present?
  end

  def system?
    PRIORITY_PRESETS.include?(preset)
  end

  private

  def name_xor_i18n_key
    errors.add(:base, 'name or name_i18n_key must be present') if name.blank? && name_i18n_key.blank?
  end

  def guard_system
    throw(:abort) if system?
  end

  def guard_system_core
    if system? && (level_changed? || preset_changed? || name_i18n_key_changed?)
      errors.add(:base, 'System priority core attributes are immutable')
      throw(:abort)
    end
  end
end
