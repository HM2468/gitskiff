# == Schema Information
#
# Table name: ticket_fields
#
#  id          :integer          not null, primary key
#  description :string(191)
#  field_type  :string           not null
#  is_system   :boolean          default(FALSE)
#  length      :integer
#  name        :string(191)
#  options     :text
#  created_at  :datetime
#  updated_at  :datetime
#  team_id     :integer
#
# Indexes
#
#  index_ticket_fields_on_team_id  (team_id)
#

class TicketField < ActiveRecord::Base
  serialize :options, coder: JSON, type: Array

  has_many :ticket_extra, dependent: :delete_all
  has_many :ticket_fields_types_refs
  has_many :operate_logs, dependent: :delete_all
  belongs_to :team, optional: true
  include NullableTeam

  validates :name, uniqueness: { scope: [ :field_type, :team_id ], message: 'A field named "%{value}" already exists for this type' },
                   length: { maximum: 30, message: 'The name is too long, it must not exceed 30 characters' }
  validates :description, length: { maximum: 100 }
  validates :field_type, inclusion: { in: ->(_) { FIELD_TYPES } }

  OPTION_LENGTH_LIMIT = 30

  # All supported field types (stored as strings in DB)
  FIELD_TYPES = %w[
    single_line multiline_text int_input date_select mono_select
    multi_select radio checkbox float_input radio_member_type
    multiple_choice_member_type
  ].freeze

  VALID_TYPES       = FIELD_TYPES
  OPTION_FIELDS     = %w[mono_select multi_select radio checkbox].freeze
  MEMBER_FIELD_TYPE_ARR = %w[radio_member_type multiple_choice_member_type].freeze

  # System fields seeded at team_id=0; names match the `name` column in ticket_fields
  SYSTEM_FIELD_KEYS = %w[
    priority label repo milestone branch
    estimated_duration state ident title created_at updated_at
    collaborators ticket_type plan_date assignee creator
    kanban kanban_column version sprint
    registered_duration left_duration started_at finished_at
  ].freeze

  # Fields whose name doubles as a display label (no custom rename needed)
  SYSTEM_NAME_KEYS = %w[priority label repo milestone branch started_at finished_at].freeze

  # Fields that cannot be deleted or renamed by users
  RESERVED_FIELD_KEYS = %w[
    state ident title created_at updated_at assignee collaborators
    ticket_type plan_date creator kanban kanban_column
    version sprint estimated_duration registered_duration left_duration
  ].freeze

  # Default fields attached to every ticket type on team creation (by field name).
  # Order determines the sort value in ticket_fields_types_refs.
  # Full seed data (with fixed IDs) lives in db/seeds/ticket_fields.rb.
  DEFAULT_TYPE_FIELD_NAMES = %w[priority label repo milestone branch started_at finished_at].freeze

  def self.system_key_for(name)
    key = name.to_s
    key if SYSTEM_FIELD_KEYS.include?(key)
  end

  def self.system_fields
    where(team_id: 0)
  end

  def self.kanban_fields
    where(team_id: 0, name: %w[kanban kanban_column])
  end

  def self.scrum_fields
    where(team_id: 0, name: %w[version sprint])
  end

  def self.required_fields
    where(team_id: 0, name: %w[ident title])
  end

  def transfer_name
    name
  end
end
