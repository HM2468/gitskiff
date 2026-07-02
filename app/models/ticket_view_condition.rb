# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_view_conditions
#
#  id             :bigint(8)        not null, primary key
#  comparator     :string
#  field_type     :string           default("")
#  logic          :string           default("and"), not null
#  property       :string           not null
#  value          :string
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  field_id       :integer          default(0)
#  ticket_view_id :integer          not null
#
# Indexes
#
#  idx_tvc_uniqueness                              (ticket_view_id,property,comparator,value,field_id) UNIQUE
#  index_ticket_view_conditions_on_ticket_view_id  (ticket_view_id)
#
class TicketViewCondition < ActiveRecord::Base
  MAX_COUNT = 20

  TICKET_ASSIGNED_ME    = 'ticket_assigned_me'
  TICKET_CREATED_BY_ME  = 'ticket_created_by_me'
  TICKET_RELATED_TO_ME  = 'ticket_related_to_me'
  TICKET_ONLY_ROOT      = 'ticket_only_root'
  TICKET_DEADLINE_TYPE  = 'ticket_deadline_type'
  TICKET_MY_FAVORITE    = 'ticket_my_favorite'

  TICKET_TYPE           = 'ticket_type'
  TICKET_STATE          = 'ticket_state'
  TICKET_STATE_CATEGORY = 'ticket_state_category'
  TICKET_ASSIFNEE       = 'ticket_assignee'
  TICKET_AUTHOR         = 'ticket_author'
  TICKET_COLLABORATOR   = 'ticket_collaborator'
  TICKET_REPO           = 'ticket_repo'
  TICKET_KANBAN         = 'ticket_kanban'
  TICKET_PRIORITY       = 'ticket_priority'
  TICKET_LABEL          = 'ticket_label'
  TICKET_CREATED_AT     = 'ticket_created_at'
  TICKET_UPDATED_AT     = 'ticket_updated_at'
  TICKET_STARTED_AT     = 'ticket_started_at'
  TICKET_FINISHED_AT    = 'ticket_finished_at'
  TICKET_PLAN_DATE      = 'ticket_plan_date'
  TICKET_PLAN_BEGIN_AT  = 'ticket_plan_begin_at'
  TICKET_PLAN_END_AT    = 'ticket_plan_end_at'
  TICKET_SPRINT         = 'ticket_sprint'
  TICKET_DURATION       = 'ticket_duration'
  TICKET_TYPE_CATEGORY  = 'ticket_type_category'
  TICKET_CUSTOM_FIELD   = 'ticket_custom_field'

  TICKET_DEADLINE_TYPE_VALUES = %w[today week month expired not_expired none].freeze

  TICKET_SYSTEM_FILTER_CONDITIONS = [
    TICKET_ASSIGNED_ME, TICKET_CREATED_BY_ME, TICKET_RELATED_TO_ME,
    TICKET_ONLY_ROOT, TICKET_MY_FAVORITE
  ].freeze

  TICKET_TYPE_PROPERTY  = 'ticket_type'
  TICKET_STATE_PROPERTY = 'ticket_state'

  MULTI_VALUE_TICKET_PROPERTIES = [
    TICKET_STATE, TICKET_STATE_CATEGORY, TICKET_TYPE, TICKET_LABEL,
    TICKET_ASSIFNEE, TICKET_COLLABORATOR, TICKET_AUTHOR, TICKET_PRIORITY
  ].freeze

  TICKET_SUPPORT_PROPERTIES = (TICKET_SYSTEM_FILTER_CONDITIONS + MULTI_VALUE_TICKET_PROPERTIES + [
    TICKET_DEADLINE_TYPE, TICKET_TYPE, TICKET_REPO, TICKET_KANBAN, TICKET_PRIORITY,
    TICKET_CREATED_AT, TICKET_CUSTOM_FIELD, TICKET_UPDATED_AT
  ]).uniq.freeze

  SYSTEM_TICKET_PROPERTIES = [
    TICKET_ASSIGNED_ME, TICKET_CREATED_BY_ME, TICKET_RELATED_TO_ME,
    TICKET_ONLY_ROOT, TICKET_DEADLINE_TYPE, TICKET_MY_FAVORITE
  ].freeze

  AND = 'and'
  OR  = 'or'
  LOGIC = [ AND, OR ].freeze

  CONTAINS              = 'contains'
  NOT_CONTAIN           = 'not_contain'
  LESS_THAN             = 'less_than'
  GREATER_THAN          = 'greater_than'
  GREATER_THAN_OR_EQUAL = 'greater_than_or_equal'
  LESS_THAN_OR_EQUAL    = 'less_than_or_equal'
  EQUAL                 = 'equal'
  NOT_EQUAL             = 'not_equal'
  BETWEEN               = 'between'

  COMPARISON_OPERATORS = {
    LESS_THAN             => '<',
    LESS_THAN_OR_EQUAL    => '<=',
    GREATER_THAN          => '>',
    GREATER_THAN_OR_EQUAL => '>=',
    EQUAL                 => '='
  }.freeze

  TICKET_SUPPORT_COMPARATOR = [
    CONTAINS, EQUAL, LESS_THAN_OR_EQUAL, GREATER_THAN_OR_EQUAL,
    GREATER_THAN, LESS_THAN, BETWEEN
  ].freeze

  TICKET_CONTAINS_SUPPORT_PROPERTIES = ([ TICKET_STATE, TICKET_ASSIFNEE, TICKET_COLLABORATOR, TICKET_TYPE,
    TICKET_PRIORITY, TICKET_LABEL, TICKET_STATE_CATEGORY, TICKET_AUTHOR,
    'ticket_custom_field_text', 'ticket_custom_field_textarea', 'ticket_custom_field_multi_enum'
  ] + TICKET_SYSTEM_FILTER_CONDITIONS).freeze

  TICKET_NOT_CONTAIN_SUPPORT_PROPERTIES = TICKET_CONTAINS_SUPPORT_PROPERTIES

  TICKET_LESS_THAN_SUPPORT_PROPERTIES = [
    TICKET_CREATED_AT, TICKET_UPDATED_AT,
    'ticket_custom_field_number', 'ticket_custom_field_date', 'ticket_custom_field_datetime'
  ].freeze

  TICKET_GREATER_THAN_SUPPORT_PROPERTIES          = TICKET_LESS_THAN_SUPPORT_PROPERTIES
  TICKET_GREATER_THAN_OR_EQUAL_SUPPORT_PROPERTIES = TICKET_LESS_THAN_SUPPORT_PROPERTIES
  TICKET_LESS_THAN_OR_EQUAL_SUPPORT_PROPERTIES    = TICKET_LESS_THAN_SUPPORT_PROPERTIES
  TICKET_BETWEEN_SUPPORT_PROPERTIES               = TICKET_LESS_THAN_SUPPORT_PROPERTIES

  TICKET_EQUAL_SUPPORT_PROPERTIES = [ TICKET_DEADLINE_TYPE, TICKET_REPO,
    TICKET_KANBAN, TICKET_CREATED_AT, TICKET_UPDATED_AT,
    'ticket_custom_field_enum', 'ticket_custom_field_boolean' ].freeze

  TICKET_NOT_EQUAL_SUPPORT_PROPERTIES = [ 'ticket_custom_field_enum' ].freeze

  belongs_to :ticket_view
  validates :ticket_view_id, :logic, :property, presence: true

  def query_value
    if SYSTEM_TICKET_PROPERTIES.include?(property)
      {
        TICKET_ASSIGNED_ME   => 'assigned-to-me',
        TICKET_CREATED_BY_ME => 'created-by-me',
        TICKET_RELATED_TO_ME => 'my-tickets',
        TICKET_ONLY_ROOT     => 0,
        TICKET_DEADLINE_TYPE => value,
        TICKET_MY_FAVORITE   => 'my-favorite'
      }[property]
    else
      value
    end
  end

  def multiple_choice?
    [ CONTAINS, NOT_CONTAIN ].include?(comparator)
  end
end
