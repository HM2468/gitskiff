class TicketState < ActiveRecord::Base
  include Ticktable::Constants

  belongs_to :team, optional: true

  validates :category, inclusion: { in: STATE_CATEGORIES }
  validates :color, presence: true
  validate  :title_xor_i18n_key

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_preset, ->(p) { where(preset: p, team_id: nil).order(:serial) }
  scope :for_team,   ->(t) { where(team_id: t, preset: STATE_CUSTOM).order(:serial) }

  def display_title(locale = I18n.locale)
    return title if title.present? && !system?
    I18n.t(title_i18n_key, locale: locale) if title_i18n_key.present?
  end

  def system?
    STATE_PRESETS.include?(preset)
  end

  private

  def title_xor_i18n_key
    errors.add(:base, 'title or title_i18n_key must be present') if title.blank? && title_i18n_key.blank?
  end

  def guard_system
    throw(:abort) if system?
  end

  def guard_system_core
    if system? && (title_i18n_key_changed? || preset_changed? || category_changed?)
      errors.add(:base, 'System state core attributes are immutable')
      throw(:abort)
    end
  end
end
