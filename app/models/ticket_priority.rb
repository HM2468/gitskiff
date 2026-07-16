# == Schema Information
#
# Table name: ticket_priorities
#
#  id                     :bigint(8)        not null, primary key
#  color                  :string(16)       default("#8C92A4"), not null
#  icon                   :string(64)       default("priority-none"), not null
#  is_system              :boolean          default(FALSE), not null
#  level                  :integer          not null
#  name                   :string(64)
#  name_i18n_key          :string(128)
#  serial                 :integer
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  ticket_priority_set_id :bigint(8)        not null
#
# Indexes
#
#  idx_tp_set_level                                   (ticket_priority_set_id,level) UNIQUE
#  index_ticket_priorities_on_ticket_priority_set_id  (ticket_priority_set_id)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_priority_set_id => ticket_priority_sets.id)
#
class TicketPriority < ActiveRecord::Base
  belongs_to :ticket_priority_set

  validates :level, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :color, presence: true
  validate  :name_xor_i18n_key

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_set, ->(set) { where(ticket_priority_set: set).order(:level) }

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
    if is_system? && (level_changed? || ticket_priority_set_id_changed? || name_i18n_key_changed?)
      errors.add(:base, 'System priority core attributes are immutable')
      throw(:abort)
    end
  end
end
