# == Schema Information
#
# Table name: ticket_states
#
#  id             :bigint(8)        not null, primary key
#  category       :string(32)       default("open"), not null
#  color          :string(16)       default("#8C92A4"), not null
#  icon           :string(64)       default("state-open"), not null
#  is_system      :boolean          default(FALSE), not null
#  preset         :integer          default(0), not null
#  serial         :integer
#  title          :string(64)
#  title_i18n_key :string(128)
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  team_id        :integer
#
# Indexes
#
#  idx_ts_preset_i18n              (preset,title_i18n_key) UNIQUE WHERE (team_id IS NULL)
#  idx_ts_team_serial              (team_id,serial) WHERE (team_id IS NOT NULL)
#  index_ticket_states_on_preset   (preset)
#  index_ticket_states_on_team_id  (team_id)
#
class TicketState < ActiveRecord::Base
  belongs_to :team, optional: true

  validates :category, inclusion: { in: Ticktable::STATE_CATEGORIES }
  validates :color, presence: true
  validate  :title_xor_i18n_key

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_preset, ->(p) { where(preset: p, team_id: nil).order(:serial) }
  scope :for_team,   ->(t) { where(team_id: t, preset: Ticktable::STATE_CUSTOM).order(:serial) }

  def display_title(locale = I18n.locale)
    return title if title.present? && !system?
    I18n.t(title_i18n_key, locale: locale) if title_i18n_key.present?
  end

  def system?
    Ticktable::STATE_PRESETS.include?(preset)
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
