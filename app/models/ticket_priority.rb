# == Schema Information
#
# Table name: ticket_priorities
#
#  id            :bigint(8)        not null, primary key
#  color         :string(16)       default("#8C92A4"), not null
#  icon          :string(64)       default("priority-none"), not null
#  is_system     :boolean          default(FALSE), not null
#  level         :integer          not null
#  name          :string(64)
#  name_i18n_key :string(128)
#  preset        :integer          default(0), not null
#  preset_name   :string           default("Custom"), not null
#  serial        :integer
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  team_id       :integer
#
# Indexes
#
#  idx_ticket_priority_team  (team_id)
#  idx_tp_preset_level       (preset,level) UNIQUE WHERE (team_id IS NULL)
#  idx_tp_team_level         (team_id,level) UNIQUE WHERE (team_id IS NOT NULL)
#
class TicketPriority < ActiveRecord::Base
  belongs_to :team, optional: true

  validates :level, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :color, presence: true
  validates :preset_name, presence: true
  validate  :name_xor_i18n_key

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_preset, ->(p) { where(preset: p, team_id: nil).order(:level) }
  scope :for_team,   ->(t) {
    team = t.is_a?(Team) ? t : Team.find(t)
    where(team_id: team.id, preset: team.priority_preset).order(:level)
  }

  def display_name(locale = I18n.locale)
    return name if name.present?
    I18n.t(name_i18n_key, locale:) if name_i18n_key.present?
  end

  private

  def name_xor_i18n_key
    errors.add(:base, 'name or name_i18n_key must be present') if name.blank? && name_i18n_key.blank?
  end

  def guard_system
    throw(:abort) if is_system?
  end

  def guard_system_core
    if is_system? && (level_changed? || preset_changed? || preset_name_changed? || name_i18n_key_changed?)
      errors.add(:base, 'System priority core attributes are immutable')
      throw(:abort)
    end
  end
end
