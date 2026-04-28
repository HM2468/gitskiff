# == Schema Information
#
# Table name: ticket_types(Ticket types)
#
#  id             :integer          not null, primary key
#  builtin_fields :text
#  category       :string(64)       default("task"), not null
#  color          :string(16)       default("#00BE2D"), not null
#  description    :string(191)      default("")
#  ident          :string(16)
#  is_system      :boolean          default(FALSE), not null
#  serial         :integer
#  state          :integer          default(1), not null
#  template       :text
#  title          :string(191)
#  created_at     :datetime
#  updated_at     :datetime
#  team_id        :integer          default(0), not null
#
# Indexes
#
#  index_ticket_types_on_category                        (category)
#  index_ticket_types_on_team_id                         (team_id)
#  index_ticket_types_on_team_id_and_category_and_state  (team_id,category,state)
#  index_ticket_types_on_team_id_and_category_and_title  (team_id,category,title) UNIQUE
#

class TicketType < ActiveRecord::Base
  #   [{ ident: "plan_time", is_required: false }]
  serialize :builtin_fields, coder: JSON, type: Array

  include Serial

  OPEN = 'open'
  CLOSED  = 'closed'

  OPEN_INT = 1
  CLOSED_INT = 0

  TICKET_TYPE_STATE = {
    OPEN => OPEN_INT,
    CLOSED => CLOSED_INT
  }

  validate :validate_builtin_fields

  validates :title, presence: true, length: { within: 1..255 }
  validates :description, length: { maximum: 255 }
  validates :title, uniqueness: { scope: [ :team_id, :category ], message: 'Ticket type name already exists' }

  validates :state, presence: true, inclusion: { in: TICKET_TYPE_STATE.values }
  validate :title_limit_validate
  validate :category_validate

  belongs_to :team
  has_many :ticket_type_state_refs, dependent: :destroy
  has_many :ticket_states, through: :ticket_type_state_refs
  has_many :tickets
  has_many :ticket_recycle_bins
  has_many :ticket_fields_types_refs, dependent: :destroy
  has_many :workflows
  has_many :ticket_fields, through: :ticket_fields_types_refs
  has_many :ticket_type_settings, dependent: :delete_all
  has_many :migrate_ticket_settings, foreign_key: 'source_type_id'
  has_many :ticket_type_project_settings, dependent: :delete_all
  after_create :init_system_field

  scope :default_types, -> { where(team_id: DEFAULT_TYPE) }

  DEFAULT_TYPE = 0
  TASK = 'task'
  BUG  = 'bug'
  FEATURE = 'feature'
  REQUIREMENT = 'requirement'
  TASK_INT = 1
  BUG_INT = 2
  REQUIREMENT_INT = 3

  TICKET_TYPE_CLOSED    = 1
  TICKET_TYPE_NOT_EXIST = 2
  TICKET_TYPE_OPEN      = 3

  VALID_TYPES = [ TASK, BUG, REQUIREMENT ]
  TICKET_TYPE_CATEGORY_MAPS = {
    TASK => 1,
    BUG => 2,
    REQUIREMENT => 3,
    FEATURE => 3
  }

  CATEGORY_INT_TO_STRING_MAPS = {
    1 => TASK,
    2 => BUG,
    3 => FEATURE
  }

  SYSTEM_TITLE_KEYS = %w[task feature requirement bug].freeze

  DISPLAY_NAMES = {
    'task'        => 'Task',
    'bug'         => 'Bug',
    'requirement' => 'Requirement',
    'feature'     => 'Requirement'
  }.freeze

  CATEGORY_NAME_MAPS = {
    1 => TASK,
    2 => BUG,
    3 => FEATURE
  }

  BUILTIN_FIELD_IDENTS = [
    'assignee_or_collaborators',
    'description',
    'plan_time',
    'project_id',
    'scrum_sprint_id',
    'scrum_version_id'
  ]

  before_validation :set_default_category

  def init_system_field
    return unless self.team

    TicketField.where(team_id: 0, is_system: true).each_with_index do |field, index|
      self.team.ticket_fields_types_refs.create({
        default_value: '',
        placeholder: '',
        ticket_field_id: field.id,
        ticket_type_id: self.id,
        sort: index
      })
    end
  end

  def to_message(repo: nil)
    display = DISPLAY_NAMES[title]
    return display if display
    repo&.visibility_public? ? self.display_title : title
  end

  def i18n_title
    DISPLAY_NAMES.fetch(title, title)
  end

  def first_open_state_id
    @first_open_state_id ||= ticket_type_state_refs.where(category: :open).order(:serial).first&.ticket_state_id
  end

  def first_closed_state_id
    @first_closed_state_id ||= ticket_type_state_refs.where(category: :closed).order(:serial).first&.ticket_state_id
  end

  def first_progressing_state_id
    @first_progressing_state_id ||= ticket_type_state_refs.where(category: :progressing).order(:serial).first.try(:ticket_state_id)
  end

  def open_state_ids
    @open_state_ids ||= ticket_type_state_refs.where(category: :open).pluck(:ticket_state_id)
  end

  def closed_state_ids
    @closed_state_ids ||= ticket_type_state_refs.where(category: :closed).pluck(:ticket_state_id)
  end

  def rejected_state_ids
    @rejected_state_id ||= ticket_type_state_refs.where(category: :rejected).pluck(:ticket_state_id)
  end

  def progressing_state_ids
    @progressing_state_ids ||= ticket_type_state_refs.where(category: :progressing).pluck(:ticket_state_id)
  end

  def using?(project_id = nil)
    if project_id.present?
      tickets.where(project_id:).exists?
    else
      tickets.exists?
    end
  end

  def title_limit_validate
    if self.errors[:title].blank? && ApplicationController.helpers.limit_string_length(self.title) > 16
      self.errors.add(:title, 'The status name can have a maximum of 8 Chinese characters or 16 English letters and symbols')

    end
  end

  def category_validate
    if self.category_changed? && ![ FEATURE, BUG, TASK ].include?(self.category)
      self.errors.add(:category, 'Ticket type attribute error')

    end
  end

  def set_default_category
    self.category ||= TASK
  end

  def to_text
    DISPLAY_NAMES.fetch(title, title)
  end

  def migrating?
    migrate_ticket_settings.find_by(state: MigrateTicketSetting::MIGRATING).present?
  end

  def all_builtin_fields
    BUILTIN_FIELD_IDENTS.map do |ident|
      field = builtin_fields.find { |bf| bf[:ident] == ident }
      field.present? ? field : { ident:, is_required: false }
    end
  end

  def structed_builtin_fields
    (all_builtin_fields || []).map { |bf| OpenStruct.new(bf) }
  end

  def required_builtin_fields
    builtin_fields.select { |bf| bf['is_required'].present? }
  end

  class << self
    def task
      @ticket_type_task ||= self.find_by(team_id: 0, ident: TASK)
    end

    def task_id
      @ticket_type_task_id ||= task.id
    end

    def ident_from_display_name(display_name)
      return display_name if SYSTEM_TITLE_KEYS.include?(display_name.to_s)
      DISPLAY_NAMES.find { |ident, name| name == display_name }&.first
    end
  end

  private

  def validate_builtin_fields
    errors.add(:builtin_fields, :invalid_object) unless builtin_fields.is_a?(Array)

    if builtin_fields.any? { |field| BUILTIN_FIELD_IDENTS.exclude?(field[:ident]) }
      errors.add(:builtin_fields, :invalid_object)
    end
  end
end
