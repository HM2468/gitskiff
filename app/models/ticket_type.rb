class TicketType < TicketFieldSet
  self.table_name = 'ticket_field_sets'

  TASK        = TICKET_TYPE_TASK
  BUG         = TICKET_TYPE_BUG
  FEATURE     = TICKET_TYPE_FEATURE
  REQUIREMENT = TICKET_TYPE_REQUIREMENT

  REQUIREMENT_INT = 1
  BUG_INT         = 2
  TASK_INT        = 3

  TICKET_TYPE_CATEGORY_MAPS = {
    TASK => TASK,
    BUG => BUG,
    FEATURE => FEATURE,
    REQUIREMENT => FEATURE
  }.freeze

  CATEGORY_INT_TO_STRING_MAPS = {
    REQUIREMENT_INT => FEATURE,
    BUG_INT => BUG,
    TASK_INT => TASK
  }.freeze

  def self.task_id
    find_by(ticket_type: TASK, team_id: nil)&.id
  end
end
