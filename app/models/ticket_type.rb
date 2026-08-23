# == Schema Information
#
# Table name: ticket_field_sets
#
#  id                     :bigint(8)        not null, primary key
#  color                  :string(16)       default("#8C92A4"), not null
#  icon                   :string(64)
#  is_system              :boolean          default(FALSE), not null
#  name                   :string(64)
#  name_i18n_key          :string(128)
#  serial                 :integer
#  ticket_type            :string(64)       not null
#  visible                :boolean          default(TRUE), not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  team_id                :integer
#  ticket_priority_set_id :bigint(8)        not null
#  ticket_state_set_id    :bigint(8)        not null
#
# Indexes
#
#  idx_field_sets_priority_set        (ticket_priority_set_id)
#  idx_field_sets_state_set           (ticket_state_set_id)
#  idx_field_sets_system_key          (name_i18n_key) UNIQUE WHERE (team_id IS NULL)
#  idx_field_sets_system_ticket_type  (ticket_type) UNIQUE WHERE (team_id IS NULL)
#  idx_field_sets_team_id             (team_id)
#  idx_field_sets_team_name           (team_id,name) UNIQUE WHERE (team_id IS NOT NULL)
#  idx_field_sets_team_ticket_type    (team_id,ticket_type) UNIQUE WHERE (team_id IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (ticket_priority_set_id => ticket_priority_sets.id)
#  fk_rails_...  (ticket_state_set_id => ticket_state_sets.id)
#
class TicketType < TicketFieldSet
  self.table_name = 'ticket_field_sets'

  ISSUE       = TICKET_TYPE_ISSUE
  BUG         = TICKET_TYPE_BUG
  FEATURE     = TICKET_TYPE_FEATURE
  REQUIREMENT = TICKET_TYPE_REQUIREMENT

  REQUIREMENT_INT = 1
  BUG_INT         = 2
  ISSUE_INT       = 3

  TICKET_TYPE_MAPS = {
    ISSUE => ISSUE,
    BUG => BUG,
    FEATURE => FEATURE,
    REQUIREMENT => FEATURE
  }.freeze

  TICKET_TYPE_INT_TO_STRING_MAPS = {
    REQUIREMENT_INT => FEATURE,
    BUG_INT => BUG,
    ISSUE_INT => ISSUE
  }.freeze

  def self.issue_id
    find_by(ticket_type: ISSUE, team_id: nil)&.id
  end
end
