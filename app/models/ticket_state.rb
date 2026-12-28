# == Schema Information
#
# Table name: ticket_states
#
#  id                  :bigint(8)        not null, primary key
#  color               :string(16)       default("#8C92A4"), not null
#  icon                :string(64)       default("state-open"), not null
#  is_system           :boolean          default(FALSE), not null
#  phase               :string(32)       default("not_started"), not null
#  serial              :integer
#  state_to_any        :boolean          default(TRUE), not null
#  title               :string(64)
#  title_i18n_key      :string(128)
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  ticket_state_set_id :bigint(8)        not null
#
# Indexes
#
#  idx_ticket_states_state_set  (ticket_state_set_id)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_state_set_id => ticket_state_sets.id)
#
class TicketState < ActiveRecord::Base
  belongs_to :ticket_state_set
  has_many :tickets, foreign_key: :state_id, inverse_of: :ticket_state

  # The ticket phase this state maps to. The value, the i18n key
  # (ticket_phases.*) and the English label are the same word; prefix: gives
  # the phase_resolved? predicate and the TicketState.phase_resolved scope
  # (a value is TicketState.phases[:resolved]), validate: turns an unknown
  # value into a validation error.
  enum :phase, TicketAttributes::STATE_PHASES.index_with(&:itself), prefix: :phase, validate: true
  validates :color, presence: true
  validate  :title_xor_i18n_key
  validate  :title_not_a_phase_name

  before_destroy :guard_system
  before_update  :guard_system_core

  scope :for_set,  ->(set) { where(ticket_state_set: set).order(:serial) }
  scope :for_team, ->(t) { joins(:ticket_state_set).where(ticket_state_sets: { team_id: t }).order(:serial) }

  # The states of the tickets outside every team — personal-repository
  # issues, whose one type (TicketType.personal_repo_issue) carries this set
  def self.default_states
    for_set(TicketType.personal_repo_issue.pick(:ticket_state_set_id))
  end

  def display_title(locale = I18n.locale)
    return title if title.present? && !is_system?
    I18n.t(title_i18n_key, locale:) if title_i18n_key.present?
  end

  def to_text
    display_title.presence || title
  end

  private

  def title_not_a_phase_name
    return if is_system? || title.blank?

    reserved = I18n.available_locales.any? do |locale|
      TicketAttributes::STATE_PHASES.any? do |phase|
        I18n.t("ticket_phases.#{phase}", locale:).strip.casecmp?(title.strip)
      end
    end
    errors.add(:title, :reserved_phase_name, title:) if reserved
  end

  def title_xor_i18n_key
    errors.add(:base, 'title or title_i18n_key must be present') if title.blank? && title_i18n_key.blank?
  end

  def guard_system
    throw(:abort) if is_system?
  end

  def guard_system_core
    if is_system? && (title_i18n_key_changed? || ticket_state_set_id_changed? || phase_changed?)
      errors.add(:base, 'System state core attributes are immutable')
      throw(:abort)
    end
  end
end
