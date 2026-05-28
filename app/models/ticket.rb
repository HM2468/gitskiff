# encoding: utf-8

# == Schema Information
#
# Table name: tickets(Issues)
#
#  id                   :integer          not null, primary key
#  branch               :string(191)
#  deadline             :datetime
#  depth                :integer          default(0), not null
#  description          :text
#  duration             :integer          default(0)
#  finished_at          :datetime
#  ident                :string(60)
#  iid                  :integer
#  noteable_count       :integer          default(0)
#  plan_started_at      :datetime
#  position             :integer          default(0)
#  priority             :integer          default(0)
#  security_hole        :boolean          default(FALSE), not null
#  sort                 :integer          default(0), not null
#  source               :string(32)
#  started_at           :datetime
#  state                :string(20)
#  state_int            :integer
#  ticket_type_category :integer          default(0), not null
#  title                :string(191)
#  top_level            :integer          default(0)
#  weights              :integer          default(0)
#  created_at           :datetime
#  updated_at           :datetime
#  assignee_id          :integer          default(0)
#  author_id            :integer
#  milestone_id         :integer          default(0)
#  parent_id            :integer          default(0)
#  project_id           :integer          default(0)
#  repo_id              :integer          default(0)
#  root_id              :integer          default(0), not null
#  scrum_sprint_id      :integer          default(0), not null
#  scrum_version_id     :integer          default(0), not null
#  team_id              :integer          default(0), not null
#  ticket_state_id      :integer          default(1)
#  ticket_type_id       :integer          default(1)
#  updated_by_id        :integer
#
# Indexes
#
#  index_on_projid_cate_mid                                   (project_id,ticket_type_category,milestone_id)
#  index_on_tickets_rid_sint_priority_created_at              (repo_id,state_int,priority,created_at)
#  index_on_tickets_tid_projid_sint_priority_created_at       (team_id,project_id,state_int,priority,created_at)
#  index_on_tickets_tid_sint_priority_created_at              (team_id,state_int,priority,created_at)
#  index_on_tid_cate_mid                                      (team_id,ticket_type_category,milestone_id)
#  index_ticket_on_t_r_state                                  (team_id,repo_id,ticket_type_id,ticket_state_id)
#  index_tickets_on_assignee_id                               (assignee_id)
#  index_tickets_on_author_id_and_updated_at                  (author_id,updated_at)
#  index_tickets_on_created_at                                (created_at)
#  index_tickets_on_ident                                     (ident)
#  index_tickets_on_milestone_id_and_ticket_state_id          (milestone_id,ticket_state_id)
#  index_tickets_on_parent_id                                 (parent_id)
#  index_tickets_on_project_id_and_parent_id                  (project_id,parent_id)
#  index_tickets_on_repo_id_and_created_at                    (repo_id,created_at)
#  index_tickets_on_repo_id_and_iid                           (repo_id,iid)
#  index_tickets_on_repo_id_and_milestone_id                  (repo_id,milestone_id)
#  index_tickets_on_repo_id_and_state_and_created_at          (repo_id,state,created_at)
#  index_tickets_on_rid_aid_type_id                           (repo_id,author_id,ticket_type_id)
#  index_tickets_on_root_id_and_sort                          (root_id,sort)
#  index_tickets_on_scrum_sprint_id                           (scrum_sprint_id)
#  index_tickets_on_scrum_version_id                          (scrum_version_id)
#  index_tickets_on_source                                    (source)
#  index_tickets_on_state_type                                (ticket_state_id,ticket_type_id)
#  index_tickets_on_t_id_and_id_and_c_at                      (team_id,id,created_at)
#  index_tickets_on_t_r_c                                     (team_id,repo_id,created_at)
#  index_tickets_on_t_state_r_c                               (team_id,ticket_state_id,repo_id,created_at)
#  index_tickets_on_team_id_and_created_at                    (team_id,created_at)
#  index_tickets_on_team_id_and_deadline                      (team_id,deadline)
#  index_tickets_on_team_id_and_project_id_and_state          (team_id,project_id,state)
#  index_tickets_on_team_id_and_repo_id_and_state             (team_id,repo_id,state)
#  index_tickets_on_team_id_and_ticket_type_id                (team_id,ticket_type_id)
#  index_tickets_on_team_id_and_ticket_type_id_and_parent_id  (team_id,ticket_type_id,parent_id)
#  index_tickets_on_ticket_type_id                            (ticket_type_id)
#  index_tickets_on_title                                     (title)
#

class Ticket < ActiveRecord::Base
  include Issuable
  include InternalId
  include Ident

  include Reaction::Reactionable
  include Gitskiff::Routes.url_helpers
  include PunditCan
  include ReadonlyTicket
  ALL_PRIORITY_NULL_VALUES     = %w[None].freeze
  ALL_PRIORITY_TRIVIAL_VALUES  = %w[Trivial P3 Low].freeze
  ALL_PRIORITY_MINOR_VALUES    = %w[Minor P2 Medium].freeze
  ALL_PRIORITY_MAJOR_VALUES    = %w[Major P1 High].freeze
  ALL_PRIORITY_CRITICAL_VALUES = %w[Urgent P0].freeze

  PRIORITY_OPTION_1 = { '0' => 'None', '1' => 'Trivial', '2' => 'Minor', '3' => 'Major', '4' => 'Urgent' }.freeze
  PRIORITY_OPTION_2 = { '0' => 'None', '1' => 'P3',      '2' => 'P2',    '3' => 'P1',    '4' => 'P0'    }.freeze
  PRIORITY_OPTION_3 = { '0' => 'None', '1' => 'Low',     '2' => 'Medium', '3' => 'High',  '4' => 'Urgent' }.freeze

  Top_Level_High   = 3
  Top_Level_Medium = 2
  Top_Level_Low    = 1
  Top_Level_Null   = 0
  ALL_TOP_LEVEL = [ Top_Level_High, Top_Level_Medium, Top_Level_Low, Top_Level_Null ]

  TYPE_IS_TICKET = 0
  TYPE_IS_TASK = 1

  STATES_AND_ALL       = %w[all open progressing closed rejected]
  STATES               = %w[open progressing closed rejected]
  ALL_STATE            = 'all'
  OPEN_STATE           = 'open'
  CLOSED_STATE         = 'closed'
  REJECTED_STATE       = 'rejected'
  PROGRESSING_STATE    = 'progressing'
  ASSIGNEE             = 'assignee'

  STATE_INT = {
    OPEN_STATE        => 40,
    PROGRESSING_STATE => 30,
    CLOSED_STATE      => 20,
    REJECTED_STATE    => 10
  }.with_indifferent_access

  COUNT_HASH_KEY       = '@ticket_count_hash@:'
  COUNT_GROUP_HASH_KEY = '@group_ticket_count_hash@:'
  COUNT_GROUP_TICKETS   = '@group_tickets_count@:'

  DEFAULT_SORT = 20

  MAX_CREATE_TICKET_COUNT = 20

  SOURCE_FORM_SCHEMA_WEB = 'form-schema-web'

  attr_accessor :close_by, :label_ids, :label_names, :collaborator_ids, :link_children, :attachment_ids, :direction, :ref_type,
                :ticket_dependence, :schedule, :skip_notify, :bulk_operate, :kanban_id, :kanban_column_id, :updated_through_object,
                :copied_ticket_id, :update_estimated_duration, :skip_ticket_type_validate, :ticket_type_exist_or_closed,
                :description_type_tmp, :description_json_tmp, :description, :reopened, :reopened_at

  attr_accessor :skip_operate_log_attrs

  attr_accessor :custom_changes

  attr_accessor :cannot_modify_attrs

  attr_accessor :skip_automation_rule

  delegate :ticket_extra, to: :ticket_info, allow_nil: true
  delegate :description_json, :description_type, to: :ticket_description, allow_nil: true

  alias_attribute :notes_count, :noteable_count
  has_one :ticket_info, dependent: :destroy
  has_many :ticket_fields, through: :ticket_type
  has_many :ticket_fields_types_refs, through: :ticket_type
  has_many :task_assignments, as: :targetable, dependent: :delete_all
  has_many :related_tickets, through: :related_ticket_tasks, source: :targetable, source_type: 'Ticket'
  has_many :related_ticket_tasks, -> { where({ task_type: 'ticketRelatedTicket', targetable_type: 'Ticket' }) }, as: :assignmentable, class_name: 'TaskAssignment', dependent: :delete_all
  has_many :related_pr_tasks, -> { where({ task_type: 'relatedticket', assignmentable_type: 'PullRequest' }) }, as: :targetable, class_name: 'TaskAssignment', dependent: :delete_all
  has_many :ticket_collaborators, dependent: :delete_all
  has_many :collaborators, through: :ticket_collaborators, source: :user
  has_many :operate_logs, as: :target, dependent: :delete_all, inverse_of: :target
  has_many :children, class_name: :Ticket, foreign_key: :parent_id, dependent: :destroy
  has_many :events, as: :target, dependent: :delete_all
  has_many :label_ticket_refs, class_name: 'LabelTicketRef', foreign_key: 'ticket_id', dependent: :delete_all
  has_many :labels, through: :label_ticket_refs, class_name: 'Label', source: :label
  has_many :pre_link_refs, class_name: 'TicketDependence', foreign_key: 'latter_ticket_id', dependent: :delete_all
  has_many :pre_tickets, -> { where('tickets.id = ticket_dependences.ticket_id') }, through: :pre_link_refs, class_name: 'Ticket', source: :pre_ticket
  has_many :latter_link_refs, class_name: 'TicketDependence', foreign_key: 'pre_ticket_id', dependent: :delete_all
  has_many :latter_tickets, -> { where('tickets.id = ticket_dependences.ticket_id') }, through: :latter_link_refs, class_name: 'Ticket', source: :latter_ticket
  has_many :dependence_link_refs, class_name: 'TicketDependence', foreign_key: 'ticket_id'
  has_many :link_tickets, -> { where('tickets.id = ticket_dependences.target_id') }, through: :dependence_link_refs, class_name: 'Ticket', source: :target_ticket
  has_many :ticket_collections, dependent: :delete_all

  # kanban column
  has_many :kanban_column_ticket_refs, dependent: :delete_all
  # migrate_ticket
  has_many :migrate_ticket_refs, dependent: :destroy
  has_many :automation_event_logs, as: :event_source

  has_many :ticket_doc_node_refs, dependent: :delete_all

  has_one :ticket_description, dependent: :destroy

  has_many :ticket_extras, foreign_key: :ticket_id, class_name: 'TicketExtra', dependent: :delete_all
  belongs_to :ticket_type
  belongs_to :ticket_state
  belongs_to :project
  belongs_to :milestone
  has_many :ticket_versions, dependent: :delete_all

  belongs_to :root_ticket, class_name: :Ticket, foreign_key: :root_id

  before_validation :set_default_values

  before_destroy :check_action_other_than_the_creator, prepend: true

  after_commit :dispatch_automation_events

  validates_each :plan_started_at, :deadline do |record, attr, value|
    if value.present? && (value.year <= 1900 || 1900+0xffff <= value.year)
      record.errors.add(attr, :not_in_range)
    end
  end
  validates :branch, length: { maximum: 191 }
  validate :assigned_validate, if: -> { skip_notify.nil? }
  validate :ticket_type_validate
  validate :milestone_validate
  validate :ticket_type_state_validate
  validate :parent_validate
  validate :duration_validate
  validate :branch_validate
  validate :validate_scrum_sprint_project
  validate :validate_scrum_version_project
  validate :validate_kanban_project
  validate :validate_migrate_ticket_setting_state, if: -> { ticket_type_id_changed? }
  validate :validate_migrate_ticket_state, if: -> { ticket_state_id_changed? }
  validates :description, length: { maximum: 65535, message: :ticket_text_is_to_long }
  validate :project_block_because_change_category_validate
  validates_with ProjectValidator
  validates_with TicketFieldValidator, on: :create
  validates_with TicketFieldValidator, on: :update
  validate :schedule_validate, on: :update, if: -> { deadline_changed? || plan_started_at_changed? }
  validate :project_validate, on: :update
  validate :workflow_validate, on: :update, if: -> { ticket_state_id_changed? }
  validate :collaborator_validate
  validate :ticket_type_status_validate


  validate :validate_started_at_and_finished_at
  before_create :on_ticket_before_create
  before_save :on_ticket_before_save
  after_create :on_ticket_after_create
  after_update :on_ticket_after_update
  after_save :on_ticket_after_save
  after_destroy :on_ticket_after_destroy
  after_commit :on_ticket_commit
  after_save :update_user_workload_statistic, :sync_value_stream

  scope :cared, ->(user) { where('tickets.assignee_id = :user OR tickets.author_id = :user', user: user.id) }
  scope :assigned, ->(user) { where(assignee_id: user) }
  scope :authored, ->(user) { where(author_id: user) }
  scope :recent, -> { order('tickets.created_at DESC') }
  scope :no_assigned, -> { where(assignee_id: 0) }
  scope :opened, -> { where(state_int: STATE_INT[OPEN_STATE]) }
  scope :closed, -> { where(state_int: STATE_INT[CLOSED_STATE]) }
  scope :is_rejected, -> { where(state_int: STATE_INT[REJECTED_STATE]) }
  scope :progressing, -> { where(state_int: STATE_INT[PROGRESSING_STATE]) }
  scope :not_finished, -> { where(state_int: [ STATE_INT[OPEN_STATE], STATE_INT[PROGRESSING_STATE] ]) }
  scope :default_state, -> { where(ticket_state_id: TicketState.default_state_ids) }
  scope :not_in_team, -> { where(team_id: 0) }
  scope :not_security_hole, -> { where(security_hole: false) }
  scope :security_hole, -> { where(security_hole: true) }
  scope :overdue_tickets, -> { where('"tickets".deadline < ?', Time.current) }
  scope :filter_security_for_anonymity, ->(user = nil) { where(security_hole: false) }
  scope :filter_security_for_visitor, ->(user) { where('"tickets".author_id = :author_id or "tickets".security_hole = :security_hole', { author_id: user.id, security_hole: false }) }
  scope :not_internal_repo, -> { joins('INNER JOIN repos ON repos.id = tickets.repo_id').where('tickets.team_id = ? OR repos.visibility = ?', 0, 'public') }
  class << self
    def ticket_url_attr_accessible
      [ 'title', 'description' ]
    end

    def format_duration(duration)
      return 0 if duration.blank? || duration.zero?
      duration % 1 > 0 ? duration : duration.to_i
    end

    def tagged_with_labels(labels)
      tickets = self.joins('INNER JOIN "label_ticket_refs" ON "label_ticket_refs"."ticket_id" = "tickets"."id"
                          INNER JOIN "labels" ON "labels"."id" = "label_ticket_refs"."label_id"')
      tickets = tickets.where(labels: { name: labels })
    end

    def tagged_with_label_ids(ids)
      ids = ids.is_a?(Array) ? ids : ids.split(',')
      ids = ids.take(20)
      self.joins(:label_ticket_refs).where('label_ticket_refs.label_id IN (?)', ids)
    end

    def fuzzy_search(keyword)
      keyword = keyword.to_s.strip
      where('"tickets".ident LIKE :ident OR "tickets".title LIKE :title', ident: "#{keyword.sub(/^#/, '')}%", title: "%#{keyword}%")
    end

    def team_fuzzy_search(keyword)
      from('tickets USE INDEX(index_tickets_on_en_id_and_id_and_c_at)').fuzzy_search(keyword)
    end

    def init_sort(ticket_ids = [], starting_sort)
      return if ticket_ids.blank?
      update_str = 'UPDATE "tickets" SET "sort" = CASE "id"'
      query_str = 'WHERE id in ('
      ticket_ids.each_with_index do |id, index|
        update_str += " WHEN #{id} THEN #{(index+1) * 20 + starting_sort.to_i}"
        query_str += "#{id},"
      end

      update_str = "#{update_str} END #{query_str.chop})"
      ActiveRecord::Base.connection.execute(update_str)
    end
    def add_operate_log_with(tickets, through_obj = nil)
      log_params = []
      tickets.each do |ticket|
        next if ticket.skip_notify
        log_params += ticket.operate_log_hash_with(through_obj)
      end
      OperateLog.batch_insert(log_params)
    end

    def my_ticket_ids(current_user)
      return [] if current_user.blank?
      ticket_ids = self.where(author_id: current_user.id).pluck(:id)
      ticket_ids += self.where(assignee_id: current_user.id).pluck(:id)
      ticket_ids += self.joins(:ticket_collaborators).where(ticket_collaborators: { user_id: current_user.id }).pluck(:id)
      ticket_ids.uniq
    end
  end

  def descendants
    all_descendants = []
    queue = children.to_a.dup

    until queue.empty?
      child = queue.shift
      all_descendants << child
      queue.concat(child.children)
    end

    all_descendants
  end

  def branch_name
    branch.present? ? branch.to_s.split('/', 3)[2] : nil
  end

  def source_form_schema_web?
    self.source == SOURCE_FORM_SCHEMA_WEB
  end

  def body
    description
  end

  def description
    @description ||= ticket_description&.description
  end

  def automation_collaborator_ids
    ticket_collaborators.pluck(:user_id)
  end

  def automation_label_ids
    labels.pluck(:id)
  end

  def ticket_state_category
    STATE_INT.invert[state_int]
  end

  def description=(desc)
    _ticket_description = ticket_description || TicketDescription.new(ticket_id: id)
    _ticket_description.description = desc
    self.custom_changes ||= {}
    self.custom_changes['description'] = _ticket_description.changes['description'] if _ticket_description.description_changed?

    @description = desc
  end

  def description_changed?
    !!custom_changes&.has_key?('description')
  end

  def changes
    super.present? ? super.merge(custom_changes || {}) : (custom_changes || {})
  end

  def previous_changes
    super.present? ? super.merge(custom_changes || {}) : (custom_changes || {})
  end

  def extra_sync_info
    fields = self.ticket_fields.where(is_system: false)
    ticket_extra = []
    fields.each do |field|
      res = self.ticket_extras.where(ticket_field_id: field.id)
      if res.exists?
        value = case field.field_type
                when 'single_line'
                  res.pluck(:value_string).join(',')
                when 'date_select'
                  res.pluck(:value_date).join(',')
                when 'multiline_text'
                  res.pluck(:value_text).join(',')
                when 'float_input'
                  res.pluck(:value_float).join(',')
                when 'int_input', 'mono_select', 'multi_select', 'radio', 'checkbox', 'multiple_choice_member_type', 'radio_member_type'
                  res.pluck(:value_int).join(',')
                end
        ticket_extra << { ticket_field: field.id, value: }
      end
    end
    ticket_extra = ticket_extra.to_json rescue ''
    ticket_info = TicketInfo.find_or_create_by(ticket_id: self.id)
    ticket_info.update(ticket_extra:)
  end

  def saved?
    id && persisted?
  end

  def not_finished?
    [ OPEN_STATE, PROGRESSING_STATE ].include?(state)
  end

  def my_notes
    Rails.cache.fetch([ '@ticket_notes@', id ].join(':'), expires_in: 1.day) {
      self.notes.to_a
    }
  end

  def workload_logs
    workload.present? ? workload.workload_logs : WorkloadLog.none
  end

  def single_link_to_ticket(current_user, pre_ticket_id, latter_ticket_id, ref_type, target_id)
    dependence = dependence_link_refs.relevant(pre_ticket_id, latter_ticket_id)
    return dependence.first if dependence.present?

    ref_params = {
      updated_through_object:,
      pre_ticket_id:,
      latter_ticket_id:,
      author_id: current_user.id,
      ref_type:,
      target_id:
    }
    dependence_link_refs.create(ref_params)
  end

  def two_way_link_to_ticket(link_ticket, current_user, ref_type = TicketDependence::NORMAL, direction = nil)
    return unless link_tickets_project_same?(link_ticket, ref_type)
    return unless link_ticket_schedule_check?(link_ticket, ref_type, direction)
    return unless link_ticket_state_check?(link_ticket, ref_type, direction)
    return unless link_ticket_pre_latter_check?(link_ticket)

    pre_ticket_id, latter_ticket_id = direction == TicketDependence::PRE ? [ link_ticket.id, id ] : [ id, link_ticket.id ]
    self.single_link_to_ticket(current_user, pre_ticket_id, latter_ticket_id, ref_type, link_ticket.id)
    ref = link_ticket.single_link_to_ticket(current_user, pre_ticket_id, latter_ticket_id, ref_type, self.id)
    ref
  end

  def destroy_two_way_link(link_ticket, current_user)
    refs = TicketDependence.relevant(link_ticket.id, id)
    refs.each { |dependence| dependence.updated_by_id = current_user.id }
    refs.destroy_all.first
  end

  def edit_two_way_link(link_ticket, current_user, opts = {})
    refs = TicketDependence.relevant(link_ticket.id, id)
    return errors.add(:base, 'Ticket relationship does not exist') unless refs.exists?

    return unless link_tickets_project_same?(link_ticket, opts[:ref_type] || refs.first.ref_type)
    return unless link_ticket_schedule_check?(link_ticket, opts[:ref_type] || refs.first.ref_type, opts[:direction])
    return unless link_ticket_state_check?(link_ticket, opts[:ref_type] || refs.first.ref_type, opts[:direction])
    return unless link_ticket_pre_latter_check?(link_ticket)

    pre_ticket_id, latter_ticket_id = opts[:direction] == TicketDependence::PRE ? [ link_ticket.id, id ] : [ id, link_ticket.id ]

    refs.each do |ref|
      ref.pre_ticket_id = pre_ticket_id || ref.pre_ticket_id
      ref.latter_ticket_id = latter_ticket_id || ref.latter_ticket_id
      ref.ref_type = opts[:ref_type] || ref.ref_type
      ref.updated_by_id = current_user.id
      ref.save!
    end
    refs.first
  end

  def close_by_pull_request(pullrequest)
    begin
      status = true
      Ticket.transaction(requires_new: true) do
        self.updated_by = pullrequest.author
        self.close_by = pullrequest
        update!(ticket_state_id: first_closed_state_id, updated_by_id: pullrequest.author_id)
      end
    rescue ActiveRecord::RecordInvalid => e
      # use sentry here
      status = false
    end
    status
  end

  def update_descendant_project
    return false unless self.root_id.zero?
    tree_tickets = Ticket.where(team_id: self.team_id, root_id: self.id)
    tree_tickets.each { |_ticket| _ticket.project_id = self.project_id }
    tree_tickets.update_all(project_id: self.project_id)
    Ticket.add_operate_log_with(tree_tickets, self)
  end

  def related_pullrequest
    @related_pullrequest ||= TaskAssignment.where(targetable_id: self.id, targetable_type: 'Ticket', task_type: 'relatedticket',  assignmentable_type: 'PullRequest').first.try(:assignmentable)
  end

  def pull_requests
    @pull_requests ||= PullRequest.joins("JOIN task_assignments ON task_assignments.assignmentable_id = pull_requests.id AND task_assignments.assignmentable_type = 'PullRequest'")
      .joins("JOIN tickets ON tickets.id = task_assignments.targetable_id AND task_assignments.targetable_type = 'Ticket' AND task_assignments.task_type = 'relatedticket'").where(tickets: { id: })
  end

  def in_team?
    self.team_id.present? && self.team_id > 0 && self.team.present?
  end

  def in_repo?
    self.repo_id.present? && self.repo_id != 0
  end

  def in_project?
    !self.project_id.to_i.zero?
  end

  def has_ticket_state?(ticket_state_id)
    return false if ticket_state_id.blank?
    self.ticket_type.ticket_states.where(id: ticket_state_id).exists?
  end

  def has_ticket_type?(ticket_type_id)
    if self.in_team?
      self.team.ticket_types.where(id: ticket_type_id).exists?
    else
      TicketType.default_types.where(id: ticket_type_id).exists?
    end
  end

  def has_system_field?(field_name)
    self.ticket_fields.any? { |f| f.name == field_name && TicketField::SYSTEM_FIELD_KEYS.include?(f.name) }
  end

  def ticket_type_category_validate(category)
    return unless (parent_category = self.parent&.ticket_type_category).present?

    if parent_category == TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::FEATURE]
      errors.add('The ticket type of the child ticket must be either requirement or task', '') unless [
        TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::FEATURE],
        TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::TASK]
      ].include?(category)
    else
      errors.add('The ticket type of the child ticket must be consistent with the parent ticket', '') unless category == parent_category
    end
  end

  def task?
    self.ticket_type_id == TicketType.task_id
  end

  def assigned_validate
    self.assignee_id ||= 0
    return unless assignee_id_changed?
    return if assignee_id == 0
    is_ticket_visitors = self.ticket_visitors.find { |user| user.id == assignee_id }.present?
    if team.present?
      errors.add(:assignee_id, :not_in_team) unless team.team_members.exists?(user_id: assignee_id) || is_ticket_visitors
    end
  end

  def milestone_validate
    self.milestone_id ||= 0
    return unless milestone_id_changed?
    return if milestone_id == 0
    if in_team?
      errors.add(:milestone_id, :not_in_team) unless team.milestones.exists?(id: milestone_id)
    end
  end

  def cancel_assigned(user)
    collaborator = self.ticket_collaborators.find_by_user_id(user.id)
    collaborator.destroy if collaborator.present?
    self.update(assignee_id: 0) if user.id == self.assignee_id
  end

  def project_block_because_change_category_validate
    return unless project_id_changed? || milestone_id_changed?

    old_project_id, new_project_id = changes[:project_id]
    m_project_id = milestone_id.to_i.zero? ? nil : milestone&.project_id

    doing_proc = ->(p_id) { Project.change_category_doing?(team_id, p_id) }

    if doing_proc.(old_project_id) || doing_proc.(new_project_id) || doing_proc.(m_project_id) || Milestone.lock_by_project?(team_id, milestone_id)
      errors.add(:base, 'Switching repo type, resources are locked')
    end
  end

  def fill_ticket_type_category(category)
    category = if category.is_a?(Integer)
      TicketType::CATEGORY_INT_TO_STRING_MAPS[category]
               elsif category.is_a?(String)
      {
        TicketType::TASK => TicketType::TASK,
        TicketType::BUG => TicketType::BUG,
        TicketType::REQUIREMENT => TicketType::FEATURE,
        TicketType::FEATURE => TicketType::FEATURE
      }[category]
               else
      nil
               end

    return unless category.present?

    default_ticket_type = if self.project_id.positive?
      self.project.ticket_types.where(category:).where(ticket_type_project_settings: { is_defaulted: true }).first
                          else
      self.team.ticket_types.where(category:).order(:serial).first
                          end

    if default_ticket_type.present?
      default_ticket_state = default_ticket_type.ticket_states.first
      return if default_ticket_state.blank?
      self.ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[default_ticket_type.category]
      self.ticket_type_id = default_ticket_type.id
      self.ticket_state_id = default_ticket_state.id
    end
  end

  def ticket_type_state_validate
    if self.new_record?
      unless self.has_ticket_type?(self.ticket_type_id)
        self.ticket_type_id = self.in_team? ? self.team.default_type.id : TicketType.task_id
      end
      self.ticket_state_id = self.first_open_state_id unless self.has_ticket_state?(self.ticket_state_id)
    else
      if self.ticket_type_id_changed?
        return errors.add(:ticket_type_id, :not_in_team) unless self.has_ticket_type?(self.ticket_type_id)
        if self.ticket_versions.exists? && self.ticket_type.category != TicketType::FEATURE
          return errors.add(:base, 'This ticket has a requirement type, it is prohibited to modify to a defect/task type')
        end
        self.ticket_state_id = self.first_open_state_id unless self.has_ticket_state?(self.ticket_state_id)
      elsif self.ticket_state_id_changed? && !self.has_ticket_state?(self.ticket_state_id)
        errors.add(:ticket_state_id, :not_belong_ticket_type)
      end
    end
  end

  def ticket_type_validate
    return if self.skip_ticket_type_validate

    ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[self.ticket_type.category].to_i

    self.ticket_type_category_validate(ticket_type_category) if parent_id_changed?

    if self.ticket_type_id_changed? && Rails.cache.get("migrate_ticket_id:#{id}").nil?
      return if self.new_record?
      return if self.parent_id.zero? && !has_children?

      prev_ticket_type_id, _ = self.changes[:ticket_type_id]

      prev_ticket_type = TicketType.find_by(id: prev_ticket_type_id)

      return unless prev_ticket_type.present?

      prev_ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[prev_ticket_type.category].to_i

      errors.add(:base, :not_allow_edit_ticket_type_category) if prev_ticket_type_category != ticket_type_category
    end
  end

  def parent_validate
    self.parent_id ||= 0

    return unless parent_id_changed?

    errors.add(:parent_id, :self_is_parent) if self.parent_id == self.id

    return self.parent_id = 0 unless in_team?
    self.parent_id = 0 unless parent.present? && updated_by.can?(:read_ticket, parent)

    errors.add(:parent_id, :is_descendant_relation) if descendant_ids.include?(parent_id)
  end

  def duration_validate
    self.duration = 0 if duration.to_i > 600000
  end

  def branch_validate
    errors.add(:branch, :wrong_format) unless branch.blank? || branch =~ /refs\/(heads|tags)+\/\S+/
  end

  def validate_scrum_sprint_project
    return unless scrum_sprint_id_changed?
    return if scrum_sprint_id.zero?
    errors.add(:scrum_sprint_id, :not_belongs_to_same_project) unless scrum_sprint&.project_id == project_id
  end

  def validate_scrum_version_project
    return unless scrum_version_id_changed?
    return if scrum_version_id.zero?
    errors.add(:scrum_version_id, :not_belongs_to_same_project) unless scrum_version&.project_id == project_id
  end

  def schedule_validate
    return if self.plan_started_at.blank? || self.deadline.blank?
    return errors.add(:schedule, :wrong_around) if self.plan_started_at.end_of_day > self.deadline.end_of_day

    self.dependence_link_refs.where(ref_type: TicketDependence::DEPENDENCE_TYPE).includes(:pre_ticket, :latter_ticket).each do |dependence|
      pre_ticket, latter_ticket = id == dependence.pre_ticket_id ? [ self, dependence.latter_ticket ] : [ dependence.pre_ticket, self ]
      target_ticket, direction = dependence.pre_ticket_id == self.id ? [ dependence.latter_ticket, TicketDependence::LATTER ] : [ dependence.pre_ticket, TicketDependence::PRE ]
      return false unless link_ticket_schedule_check?(target_ticket, dependence.ref_type, direction)
    end
  end

  def validate_kanban_project
    return unless project_id_changed? || (kanban_id.present? && kanban_column_id.present?)
    return if project_id&.zero?
    return unless project&.is_kanban?
    if kanban_id.blank? || kanban_column_id.blank? || !project.kanban_columns.where(kanban_id:, id: kanban_column_id).exists?
      errors.add(:base, 'The associated Kanban does not belong to the associated repo')
    end
  end

  def state_validate?
    self.dependence_link_refs.where(ref_type: [ TicketDependence::DEPENDENCE_TYPE ]).includes(:pre_ticket, :latter_ticket).each do |ref|
      link_ticket, direction = ref.pre_ticket_id == self.id ? [ ref.latter_ticket, 'latter' ] : [ ref.pre_ticket, 'pre' ]
      return false  unless self.link_ticket_state_check?(link_ticket, ref.ref_type, direction)
    end
    true
  end

  def validate_migrate_ticket_setting_state
    return if Rails.cache.get(migrate_ticket_key).to_i == 1
    migrating = MigrateTicketSetting.find_by(team_id:, source_type_id: ticket_type_id_change, state: MigrateTicketSetting::MIGRATING)
    errors.add(:base, 'This Ticket type is being migrated and cannot be edited or created') if migrating.present?
  end

  def validate_migrate_ticket_state
    locked_states = Rails.cache.read(::TicketTypes::StateMigrate.cache_key_for_lock(self.ticket_type_id))
    return unless locked_states.present?
    if locked_states[:source_state_id] == self.ticket_state_id
      errors.add(:base, 'The status of this ticket is being migrated, so switching or creating tickets with this status is not allowed')

    end
  end

  def title_to_link
    ticket_path = if team
      ProUrl.ticket(self)
                  else
      Gitskiff::Application.routes.url_helpers.repo_ticket_path(repo, ticket)
                  end
    ticket_title = self.slice_title(14)
    ActionController::Base.helpers.link_to("##{self.ident} #{ticket_title}", ticket_path)
  end

  def slice_title(number)
    number = number.to_i
    return self.title if number.zero?

    self.title.length > number+2 ? "#{self.title.slice(0..number)}..." : self.title
  end

  def project_validate
    return unless project_id_changed?

    return if project_id_was == 0

    if parent_id > 0
      unless parent.project_id == self.project_id
        errors.add(:base, 'The current ticket has parent or associated tickets, so the associated repo cannot be modified')
      end
    end
  end

  def first_open_state_id
    ticket_type.first_open_state_id
  end

  def first_closed_state_id
    ticket_type.first_closed_state_id
  end

  def first_progressing_state_id
    ticket_type.first_progressing_state_id
  end

  def closed_state_ids
    ticket_type.closed_state_ids
  end

  def rejected_state_ids
    ticket_type.rejected_state_ids
  end

  def progressing_state_ids
    ticket_type.progressing_state_ids
  end

  def is_closed?
    state == CLOSED_STATE
  end

  def is_rejected?
    state == REJECTED_STATE
  end

  def is_open?
    state == OPEN_STATE
  end

  def is_progressing?
    state == PROGRESSING_STATE
  end

  def expired?
    self.deadline < Time.now
  end

  def add_collaborator(user_id)
    collaborator = ticket_collaborators.find_or_initialize_by(user_id:)
    collaborator.current_user_id = updated_by_id
    collaborator.updated_through_object = updated_through_object
    collaborator.save
  end

  def remove_collaborator(user_id)
    collaborator = ticket_collaborators.find_by(user_id:)
    if collaborator
      collaborator.current_user_id = updated_by_id
      collaborator.updated_through_object = updated_through_object
      collaborator.destroy
    end
  end

  def get_ticket_state_message
    title = ticket_state.to_text
    "system:#{ticket_state.is_system_state?}|#{ticket_state.icon}|#{ticket_state.color}|#{title}"
  end

  def descendant_ids(child_ids = nil, all_ids = [])
    return [] if self.id == self.parent_id
    child_ids = self.children.pluck(:id) if child_ids.nil?
    if child_ids.present?
      all_ids += child_ids
      child_ids = Ticket.where(parent_id: child_ids).pluck(:id)
      descendant_ids(child_ids, all_ids)
    else
      all_ids
    end
  end

  def add_operate_log_with(through_obj = nil)
    log_params = operate_log_hash_with(through_obj)
    OperateLog.batch_insert(log_params)
  end

  def operate_log_hash_with(through_obj)
    return if skip_notify
    begin
      changes_map = self.changes.presence || self.previous_changes.presence || {}
      changes_map = changes_map.merge(self.custom_changes || {})

      return [] if changes_map.blank?
      log_params = []
      log_base = {
        user_id: self.updated_by_id,
        target_id: self.id,
        target_type: self.class.name
      }

      is_new = changes_map.keys.include?('id') && changes_map['id'].first.blank?
      if is_new
        log = log_base.merge({
          state_type: TicketOperateLog::STATE_TYPE[:create],
          after_change_value: self.ticket_type.title,
          after_change_id:  self.ticket_type.id,
          user_id: self.updated_by_id
        })

        if through_obj.present?
          log[:through_type]  = through_obj.class.name
          log[:through_value] = through_obj.send(TicketOperateLog.value_base(log[:through_type]))
          log[:user_id] = through_obj.author_id if through_obj.is_a?(PullRequest)
          log[:through_id] = through_obj.id
        end

        log_params.push(log)
      else
        changes_map.each do |key, value|
          next unless TicketOperateLog::TICKET_FIELD.include?(key)
          next if is_new && %w[title description ticket_type_id ticket_state_id].include?(key)
          next if key == 'security_hole' && value[0] && !value[1]
          next if (self.skip_operate_log_attrs || []).include?(key)

          log = {}.merge(log_base)
          if TicketOperateLog::ATTRIBUTES.include?(key)
            plan_time = %w[plan_started_at deadline]
            if (plan_time + %w[started_at finished_at]).include?(key)
              next if value[0]&.to_s(:date_consec) == value[1]&.to_s(:date_consec) && plan_time.include?(key)
              value[0] = value[0]&.to_s(:date_to_sec)
              value[1] = value[1]&.to_s(:date_to_sec)
            end
            log[:before_change_value], log[:after_change_value] = value[0], value[1]
          elsif TicketOperateLog::BELONGS_TO.include?(key)
            change_type = TicketOperateLog.klass_base(key)
            value_base = TicketOperateLog.value_base(change_type)

            log[:before_change_id], log[:after_change_id] = value
            log[:change_type] = change_type

            if OperateLog::NOT_SET.exclude?(log[:before_change_id])
              log[:before_change_value] = change_type.constantize.find(log[:before_change_id]).send(value_base)
            end
            if OperateLog::NOT_SET.exclude?(log[:after_change_id])
              log[:after_change_value] = change_type.constantize.find(log[:after_change_id]).send(value_base)
            end
          end

          state_type_name = 'change_description' if key == 'description' # description maybe NULL or ''
          state_type_name ||= OperateLog::NOT_SET.include?(log[:before_change_value]) ? "setting_#{key}" : "change_#{key}"
          log[:state_type] = TicketOperateLog::STATE_TYPE[state_type_name.to_sym]

          if through_obj.present?
            log[:through_type]  = through_obj.class.name
            log[:through_value] = through_obj.send(TicketOperateLog.value_base(log[:through_type]))
            log[:user_id] = through_obj.author_id if through_obj.is_a?(PullRequest)
            log[:through_id] = through_obj.id
          elsif log[:change_type] == 'TicketState' && self.is_closed? && self.close_by.present?
            if self.close_by.is_a?(String)
              log[:through_type] = 'Commit'
              log[:through_value] = self.close_by
            else
              through = self.close_by
              log[:through_id] = through.id
              log[:through_type]  = through.class.name
              log[:through_value] = through.send(TicketOperateLog.value_base(log[:through_type]))
              log[:user_id] = through.author_id if through.is_a?(PullRequest)
            end
          end
          log_params.push(log)
        end
      end
    rescue Exception => e
      Gitskiff::AppLogger.error("Error: class:#{self.class}, method:#{__method__}: error message = #{e.message}")
    end

    log_params
  end

  def brother
    brothers = Ticket.where(parent_id:) unless parent_id.zero?
    brothers ||= Ticket.where(project_id:, parent_id: 0) unless project_id.zero?
    brothers = brothers.where('id != ?', id) unless self.new_record?
    brothers
  end

  def root_node
    root_id.zero? ? self : root_ticket
  end

  def brother_max_sort
    brother.order('sort asc').last&.sort.to_i
  end

  def has_children?
    children.exists?
  end

  def descendant_size
    Ticket.where(id: descendant_ids).size
  end

  def link_ticket_schedule_check?(link_ticket, ref_type, direction)
    return true if ref_type == TicketDependence::NORMAL
    pre_ticket, latter_ticket = direction == TicketDependence::PRE ? [ link_ticket, self ] : [ self, link_ticket ]

    return true if pre_ticket.deadline.blank? || pre_ticket.plan_started_at.blank? || latter_ticket.deadline.blank? || latter_ticket.plan_started_at.blank?

    status = case ref_type.to_s
             when TicketDependence::FS
      pre_ticket.deadline.end_of_day <= latter_ticket.plan_started_at.end_of_day
             when TicketDependence::FF
      pre_ticket.deadline.end_of_day <= latter_ticket.deadline.end_of_day
             when TicketDependence::SS
      pre_ticket.plan_started_at.end_of_day <= latter_ticket.plan_started_at.end_of_day
             when TicketDependence::SF
      pre_ticket.plan_started_at.end_of_day <= latter_ticket.deadline.end_of_day
             else
      true
             end

    errors.add(:schedule, ref_type.to_sym, { pre_ticket: pre_ticket.title_to_link, latter_ticket: latter_ticket.title_to_link }) unless status
    status
  end

  def link_ticket_state_check?(link_ticket, ref_type, direction)
    return true if ref_type == TicketDependence::NORMAL
    pre_ticket, latter_ticket = direction == TicketDependence::PRE ? [ link_ticket, self ] : [ self, link_ticket ]

    status = case ref_type.to_s
             when TicketDependence::FF
      pre_ticket.is_closed? || !latter_ticket.is_closed?
             when TicketDependence::FS
      pre_ticket.is_closed? || latter_ticket.is_open?
             when TicketDependence::SF
      !pre_ticket.is_open? || !latter_ticket.is_closed?
             when TicketDependence::SS
      !pre_ticket.is_open? || latter_ticket.is_open?
             else
      false
             end

    errors.add(:state, ref_type.to_sym, { pre_ticket: pre_ticket.title_to_link, latter_ticket: latter_ticket.title_to_link }) unless status
    status
  end

  #
  #
  #
  def ticket_visitors
    @ticket_visitors ||= begin
      return community_edition_visitor if self.team.blank?
      users = []
      assigneer = self.assignee
      if self.assignee_id_changed?
        old_assigneer = User.find_by_id self.assignee_id_was
        assigneer = old_assigneer if old_assigneer.present? && (old_assigneer.is_team_member_history?(self.team_id) || self.team.users_with_cache.select { |team_user| team_user.id == old_assigneer.id }.blank?)
      end
      ([ assigneer, self.author ] + self.collaborators).each do |user|
        next if user.blank? || users.include?(user)
        users << user if user.is_team_member_history?(self.team_id)
      end
      author_ids = self.notes.pluck(:author_id).uniq
      comment_users = []
      User.where(id: author_ids).each do |user|
        next if users.include?(user)
        comment_users << user if self.team.users_with_cache.select { |team_user| team_user.id == user.id }.blank? || user.is_team_member_history?(self.team_id)
      end
      can_assignee_users = users + comment_users
      can_assignee_users.blank? ? User.none : can_assignee_users
    end
  end

  #
  #
  #
  def community_edition_visitor
    author_ids = self.notes.pluck(:author_id).uniq
    User.where(id: author_ids + [ self.author_id ])
  end

  def link_ticket_pre_latter_check?(link_ticket)
    errors.add(:base, 'Ticket cannot be associated with itself') if link_ticket.id == self.id
    link_ticket.id != self.id
  end

  def link_tickets_project_same?(link_ticket, ref_type)
    return true if ref_type == TicketDependence::NORMAL
    return true if !self.project_id.zero? && self.project_id == link_ticket.project_id
    errors.add(:base, 'Tickets from different repos can only generate relationships associated with the normal type')
    false
  end

  def move_subtree(position = {})
    begin
      ActiveRecord::Base.transaction do
        tickets = Ticket.where(id: position.values, team_id:).index_by(&:id)
        return errors.add(:base, 'Missing reference ticket for moving nodes') if tickets.size != position.size

        parent_ticket = tickets[position[:parent_id].to_i]
        pre_ticket = tickets[position[:pre_id].to_i]
        next_ticket = tickets[position[:next_id].to_i]

        brother = pre_ticket || next_ticket
        if brother.present?
          return errors.add(:base, 'Incorrect reference ticket for movings') if pre_ticket.present? && next_ticket.present? && pre_ticket.parent_id != next_ticket.parent_id
          return errors.add(:base, 'Incorrect reference ticket for movings') if brother.parent_id.zero? && brother.project_id != project_id
          new_parent_id = brother.parent_id

          new_root_id   = brother.root_id
          new_depth     = brother.depth
          pre_sort      = pre_ticket.try(:sort).to_i
          next_sort     = next_ticket.try(:sort).to_i

          if pre_ticket.present?
            interval = (pre_sort - next_sort) / 2
          else
            interval = -DEFAULT_SORT
          end

          if interval.zero?
            new_sort = brother.sort + DEFAULT_SORT
            brothers = team.tickets.where(project_id: brother.project_id, parent_id: brother.parent_id)
            pre_brothers = brothers.where('sort >= ?', pre_sort).order('sort asc')
          else
            new_sort = brother.sort - interval
          end
        else
          new_parent_id = parent_ticket.id
          new_root_id   = parent_ticket.root_id.zero? ? parent_ticket.id : parent_ticket.root_id
          new_depth     = parent_ticket.depth + 1
          new_sort      = DEFAULT_SORT
        end

        Ticket.where(id:).update_all(parent_id: new_parent_id, root_id: new_root_id, depth: new_depth, sort: new_sort)

        depth_interval = new_depth - depth
        new_root_id = new_root_id.zero? ? id : new_root_id
        sql_str = ''
        sql_str += "root_id = #{new_root_id}" if root_id != new_root_id

        if self.depth != new_depth
          sql_str += ',' if sql_str.present?
          sql_str += " depth = depth + (#{depth_interval})"
        end

        if sql_str.present?
          Ticket.where(id: self.descendant_ids).update_all(sql_str)
        end

        self.parent_id = new_parent_id
        self.add_operate_log_with
      end
    rescue Exception => ex
      Gitskiff::AppLogger.info "#{__method__} error: #{ex.message}"
      errors.add(:base, 'Failed to move node')
    end
  end

  def participant_ids
    user_ids = [ self.author_id ]
    user_ids += self.collaborators.pluck(:user_id)
    user_ids.push(self.assignee_id) if self.assignee_id.present?
    user_ids
  end

  def workflow_validate
    return true if team_id.zero?
    return true if ticket_type_id_changed?

    is_en_admin = -> { !!updated_by&.team_member(team)&.is_admin? }
    is_project_admin = -> { project_id > 0 && !!project&.is_assignee?(updated_by&.id) }
    return true if is_en_admin.call || is_project_admin.call

    old_state_id, new_state_id = ticket_state_id_change

    ref = ticket_type.ticket_type_state_refs.find_by(ticket_state_id: old_state_id)

    workflow = ticket_type.workflows.find_by(state_id: old_state_id, next_state_id: new_state_id)

    ticket_state = TicketState.find_by(id: new_state_id)

    return true if ref&.state_to_any? && workflow.blank?

    if !ref&.state_to_any? && workflow.blank?
      errors.add(:base, ('Due to the state transition restrictions in the workflow, the current state cannot be transitioned to %{ticket_state_title}' % { ticket_state_title: ticket_state.i18n_title })) if ticket_state
      return false
    end

    return true if close_by.is_a?(Ticket)
    return true unless workflow&.workflow_auths&.exists?

    if updated_by.blank?
      errors.add(:base, ('Cannot progress to %{ticket_state_title} due to permission configuration in the workflow' % { ticket_state_title: ticket_state&.title }))
      return false
    end

    updated_role = []
    updated_role << WorkflowAuth::TICKET_CREATOR if updated_by&.id == author_id
    updated_role << WorkflowAuth::TICKET_ASSIGNEE if updated_by&.id == assignee_id
    updated_role << WorkflowAuth::TICKET_COLLABORATOR if ticket_collaborators.where(user_id: updated_by&.id).exists?
    return true if workflow.workflow_auths.where(auth_type: updated_role, auth_id: 0).exists?

    role_id = team.all_team_members.find_by(user_id: updated_by.id)&.role_id

    unless workflow.workflow_auths.where(auth_type: WorkflowAuth::TEAM_ROLE, auth_id: role_id).exists?
      errors.add(:base, ('Cannot progress to %{ticket_state_title} due to permission configuration in the workflow' % { ticket_state_title: ticket_state&.title }))
    end
  end

  def collaborator_validate
    old_collaborator_ids = ticket_collaborators.pluck(:user_id)
    new_collaborator_ids = (collaborator_ids || []) - old_collaborator_ids - [ '' ]
    return if new_collaborator_ids.blank?
    can_assignee_users_ids = can_assignee_users.map(&:id)
    new_collaborators  = User.where(id: new_collaborator_ids)

    new_collaborators.each do |user|
      errors.add(:base, ('The user %{name} does not have the assigned permission.' % { name: user.name })) unless can_assignee_users_ids.include?(user.id)
    end
    if new_collaborator_ids.include?(assignee_id)
      errors.add(:base, 'Cannot assign a person as both the assignee and collaborator.')
    end
  end

  def ticket_type_status_validate
    return if self.project_id_changed? && self.project_id == 0 && !self.ticket_type_id_changed?
    if self.ticket_type_exist_or_closed || !(self.new_record? || self.ticket_type_id_changed? || self.project_id_changed?) || self.team.blank?
      return
    end
    return errors.add(:base, '%{title} Ticket type %{ticket_type_title} does not exist') unless  ticket_type = self.team.ticket_types.find_by(id: self.ticket_type_id)
    unless ticket_type.state?
      self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_CLOSED
      return errors.add(:base, ('%{title} Ticket type %{ticket_type_title} has been closed' % { title: 'Team', ticket_type_title: ticket_type.i18n_title }))
    end
    if self.project_id > 0
      ticket_type_project_setting = ticket_type.ticket_type_project_settings.find_by(team_id:, project_id: self.project_id)
      if ticket_type_project_setting.blank?
        self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_NOT_EXIST
        return errors.add(:base, ('%{project_name} repo ticket type %{ticket_type_title} does not exist' % { project_name: self.project.name, ticket_type_title: ticket_type.i18n_title }))
      end
      unless ticket_type_project_setting.state?
        self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_CLOSED
        errors.add(:base, ('%{title} Ticket type %{ticket_type_title} has been closed' % { title: self.project.name, ticket_type_title: ticket_type.i18n_title }))
      end
    end
  end

  def incr_or_init_redis_key_everyday(key, day_num = 1.day)
    return if self.source == 'system-team'
    if !!Rails.cache.fetch(key)
      Rails.cache.incr key
    else
      ex_at = (Date.today.to_time + day_num).to_i - Time.now.to_i
      Rails.cache.setex key, ex_at, 1
    end
  end

  def star_by?(user)
    return false unless user
    TicketCollection.exists?(ticket_id: id, user_id: user.id)
  end

  def labels
    association_namespace = association(:labels)
    association_namespace.target = labels_with_cache unless association_namespace.loaded?
    super
  end

  def labels_with_cache
    LabelTicketRef.labels_with_cache(self)
  end


  def delete_attributes
    html_url = if in_repo?
                 repo ? repo_ticket_url(repo, self) : ''
               else
                 team ? ProUrl.ticket(self) : ''
               end
    self.attributes.merge(
      {
        'html_url' => html_url,
        'label_ids' => labels.map(&:id),
        'collaborator_ids' => collaborator_ids,
        'comments' => notes_count,
        'bulk_operate' => self.bulk_operate
      }
    )
  end

  def migrate_ticket_key
    "migrate_ticket_id:#{id}"
  end

  def migrating?
    MigrateTicketSetting.find_by(team_id:, state: MigrateTicketSetting::MIGRATING, source_type_id: ticket_type_id).present?
  end

  def biz_attribute_keys
    keys = attributes.keys
    return keys if project.blank?

    case project.category
    when Project::SCRUM
      keys - [ 'milestone_id' ]
    when Project::STANDARD
      keys - [ 'scrum_sprint_id', 'scrum_version_id' ]
    else
      keys
    end
  end

  private

  def update_user_workload_statistic
    project_id_changes = changes['project_id']
    milestone_id_changes = changes['milestone_id']
    sprint_id_changes = changes['scrum_sprint_id']
    return if project_id_changes.blank? && milestone_id_changes.blank? && sprint_id_changes.blank?

    workload_logs.find_each do |log|
      prev_stat = UserWorkloadStatistic.find_by(
        team_id:,
        user_id: log.owner_id,
        date: log.registered_at,
        project_id: project_id_changes.try(:first) || project_id,
        scrum_sprint_id: sprint_id_changes.try(:first) || scrum_sprint_id,
        milestone_id: milestone_id_changes.try(:first) || milestone_id
      )
      if prev_stat
        new_duration = prev_stat.duration - log.duration
        prev_stat.update!(duration: new_duration)
      end

      new_stat = UserWorkloadStatistic.find_or_initialize_by(
        team_id:,
        user_id: log.owner_id,
        date: log.registered_at,
        project_id:,
        scrum_sprint_id:,
        milestone_id:
      )
      new_duration = new_stat.duration + log.duration
      new_stat.update!(duration: new_duration)
    end
  end

  def set_default_values
    self.project_id = 0 if project_id.nil?
    self.scrum_sprint_id = 0 if scrum_sprint_id.nil?
    self.scrum_version_id = 0 if scrum_version_id.nil?
  end

  def check_ticket_type_required_fields
    return unless ticket_type

    ticket_type.required_builtin_fields.each do |field|
      case field['ident']
      when 'assignee_or_collaborators'
        if assignee_id.zero? && collaborator_ids.blank?
          errors.add(:base, 'Assignee  or collaborator must fill in one ticket')
        end
      when 'description'
        errors.add(:description, :blank) if description.blank?
      when 'plan_time'
        if plan_started_at.blank? && deadline.blank?
          errors.add(:base, 'Planned time must fill in at least one field')
        end
      when 'project_id'
        errors.add(:project_id, :blank) if project_id.blank?
      end
    end
  end

  def validate_started_at_and_finished_at
    self.cannot_modify_attrs ||= []
    cannot_modify_attrs = self.changes.keys & %W[started_at finished_at]

    return if cannot_modify_attrs.blank?
    self.cannot_modify_attrs = cannot_modify_attrs

    return unless self.started_at.present? && self.finished_at.present?

    return if self.started_at <= self.finished_at
    errors.add(:base, 'The actual start time cannot be greater than the actual completion time')
  end

  def dispatch_automation_events
    event_params = {
      team_id:,
      trigger_user_id: Gitskiff::SafeRequestStore.store[:current_user]&.id
    }

    return false if event_params[:team_id].blank? || event_params[:trigger_user_id].blank?

    if transaction_include_any_action?([ :create ])
      ::Automation::EventDispatcher.call('created_ticket', self, event_params)
    elsif !skip_automation_rule && transaction_include_any_action?([ :update ]) && previous_changes.present?
      changes = previous_changes.slice(*Automation::EventHandlers::UpdatedTicketField::TICKET_ATTRIBUTES)

      changes['description'] = [ 'old', 'new' ] if changes.key?('description')

      if changes.present?
        event_params[:event_source_changes] = changes
        ::Automation::EventDispatcher.call('updated_ticket_field', self, event_params)
      end
    end
  end

  def contain_action_other_than_the_creator?
    false
  end

  def link_children_observer
  end

  def check_action_other_than_the_creator
    if contain_action_other_than_the_creator?
      errors.add(:base, 'The current ticket has multiple participants and you cannot delete this ticket. If you need to delete it, please contact the repository author or administrator.')
      false
    end
  end

  def sync_value_stream
    if self.project_id_changed? || self.scrum_sprint_id_changed? || self.milestone_id_changed? || self.repo_id_changed? || self.ticket_state_id_changed?
      ticket_value_stream = TicketValueStream.find_or_initialize_by(ticket_id: self.id, ticket_state_id: self.ticket_state_id)
      attrs = {
        team_id: self.team_id,
        state_int: self.state_int,
        project_id: self.project_id,
        scrum_sprint_id: self.scrum_sprint_id,
        milestone_id: self.milestone_id,
        repo_id: self.repo_id,
        updated_by_id: Gitskiff::SafeRequestStore.store[:current_user]&.id || self.updated_by_id || self.author_id
      }
      attrs = attrs.merge(changed_at: Time.current) if self.ticket_state_id_changed? || ticket_value_stream.changed_at.blank?
      ticket_value_stream.update(attrs)
    end
  end

  # --- Callbacks migrated from TicketObserver + ActivityObserver ---

  def on_ticket_before_create
    add_template_desc if parent_id.to_i > 0
    init_root_sort_depth_observer
    automatical_schedule_observer
  end

  def on_ticket_before_save
    self.title = title.is_a?(String) ? title[0..191] : title
    self.description = description.is_a?(String) ? description[0..65535] : description
    self.deadline = deadline.try(:end_of_day)

    if ticket_type_id_changed? && ticket_versions.exists?
      self.ticket_type_id = ticket_type_id_was if TicketType.find_by(id: ticket_type_id)&.category != TicketType::FEATURE
    end

    if new_record? || ticket_state_id_changed? || ticket_type_id_changed?
      self.ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[ticket_type.category].to_i
      self.state = if closed_state_ids.include?(ticket_state_id)
                     Ticket::CLOSED_STATE
                   elsif rejected_state_ids.include?(ticket_state_id)
                     Ticket::REJECTED_STATE
                   elsif progressing_state_ids.include?(ticket_state_id)
                     Ticket::PROGRESSING_STATE
                   else
                     Ticket::OPEN_STATE
                   end
      self.state_int = Ticket::STATE_INT[state]
      link_ticket_state_check_observer
    end

    self.top_level = 0 if is_closed? || is_rejected?
    self.priority ||= 0
    self.branch = nil if branch == '' || (persisted? && repo_id_changed?)

    started_finished_date_observer

    if project_id_changed? &&
       project_id.positive? &&
       !project.ticket_type_project_settings.where(ticket_type_id:).exists?
      fill_ticket_type_category(ticket_type_category)
    end

    if project_id_changed? && (project&.is_scrum? || project_id != milestone.try(:project_id))
      self.milestone_id = 0
    elsif milestone_id_changed? && milestone.try(:project).present?
      self.project_id = milestone.project_id
    end

    if project_id_changed? && project_id != 0 && project&.is_kanban?
      self.scrum_version_id = 0
      self.scrum_sprint_id = 0
    end

    if project_id_changed? && parent_id.zero?
      self.sort = calculate_sort_observer
    end

    if new_record? && parent_id.positive? && scrum_sprint_id.to_i.zero?
      self.scrum_sprint_id = parent&.scrum_sprint_id.to_i
    end

    if scrum_sprint_id != 0 && plan_started_at.blank? && deadline.blank?
      self.plan_started_at = scrum_sprint.started_at
      self.deadline = scrum_sprint.finished_at
    end

    if parent_id_changed?
      parent_id_changed_handler_observer
    end

    if scrum_sprint_id != 0 && project_id_changed? && project_id_was != 0
      if project_id == 0 || scrum_sprint&.project_id != project_id
        self.scrum_sprint_id = 0
      end
    end

    if scrum_version_id != 0 && project_id_changed? && project_id_was != 0
      if project_id == 0 || scrum_version&.project_id != project_id
        self.scrum_version_id = 0
      end
    end
  end

  def on_ticket_after_create
    keys = [ "#{Ticket::COUNT_HASH_KEY}#{repo_id}" ]
    keys << "#{Ticket::COUNT_GROUP_HASH_KEY}#{try(:repo).try(:namespace_id)}"
    keys << "#{Ticket::COUNT_GROUP_TICKETS}#{try(:repo).try(:namespace_id)}"
    Rails.cache.delete_multi(Array(keys))

    UserStatistic.ticket_statistics_add(self, :create)
    TicketStatistics.add_statistics(self, changes['state'].join('-')) if changes['state']

    # ActivityObserver: create event on create
    create_activity_event(Event::CREATED, nil, get_ticket_state_message)
  end

  def on_ticket_after_update
    keys = [ "#{Ticket::COUNT_HASH_KEY}#{repo_id}" ]
    keys << "#{Ticket::COUNT_GROUP_HASH_KEY}#{try(:repo).try(:namespace_id)}"
    keys << "#{Ticket::COUNT_GROUP_TICKETS}#{try(:repo).try(:namespace_id)}"
    keys << "@ticket_assignee@:#{id}"
    keys << "@ticket_milestone@:#{id}"
    Rails.cache.delete_multi(Array(keys))
    notes.update_all(repo_id:) if repo_id_changed?
    after_state_change_observer if state_changed?
    link_children_observer if link_children.present?
    if assignee_id_changed? && assignee_id.to_i > 0 && assignee_id_was.to_i > 0 &&
       assignee_id_was == updated_by_id
      add_collaborator(assignee_id_was)
    end

    # ActivityObserver: create changed_state event on update
    if ticket_state_id_changed?
      create_activity_event(Event::CHANGED_STATE, nil, get_ticket_state_message)
    end
  end

  def on_ticket_after_save
    add_operate_log_with(updated_through_object)
    if copied_ticket_id.present? && (copied = team.tickets.find_by(id: copied_ticket_id))
      operate_logs.create(
        state_type: TicketOperateLog::STATE_TYPE[:copy_ticket],
        after_change_value: copied.ident,
        user_id: updated_by&.id
      )
      copied.operate_logs.create(
        state_type: TicketOperateLog::STATE_TYPE[:ticket_copied],
        after_change_value: ident,
        user_id: updated_by&.id
      )
    end
    is_new = changes.keys.include?('id') && changes['id'].first.blank?
    add_attachments_observer if is_new && attachment_ids.present?

    if label_ids.is_a?(Array)
      update_label_ids_observer
    elsif label_names.is_a?(Array)
      update_label_names_observer
    end
    update_collaborator_ids_observer if collaborator_ids.is_a?(Array)

    sync_description_observer
    kanban_project_handler_observer
    sync_workload_handler_observer
    sync_cannot_modify_attrs_observer
  end

  def on_ticket_after_destroy
    keys = [ "#{Ticket::COUNT_HASH_KEY}#{repo_id}" ]
    keys << "#{Ticket::COUNT_GROUP_TICKETS}#{try(:repo).try(:namespace_id)}"
    keys << "@ticket_assignee@:#{id}"
    keys << "@ticket_milestone@:#{id}"
    Rails.cache.delete_multi(Array(keys))

    UserNotification.where(target_type: 'Ticket', target_id: id.to_s).delete_all
  end

  def on_ticket_commit
    gen_noti_params = lambda do |action, assignee_id = nil|
      { action:,
        actor: updated_by_id,
        target_id: id
      }.merge(assignee_id.nil? ? {} : { assignee_id: })
    end

    if transaction_include_any_action?([ :create ])
      NotificationWorker.perform_async(:ticket, gen_noti_params.(:new)) unless skip_notify
      WebHook.execute(:ticket_hooks, self, action: 'open') unless skip_notify
    elsif transaction_include_any_action?([ :update ])
      if previous_changes.has_key?(:ticket_state_id)
        NotificationWorker.perform_async(:ticket, gen_noti_params.(:state_change)) unless bulk_operate
        WebHook.execute(:ticket_hooks, self, action: 'state_change')
      end
      if previous_changes.has_key?(:assignee_id)
        previous_assginee_id, current_assginee_id = previous_changes[:assignee_id]
        NotificationWorker.perform_async(:ticket, gen_noti_params.(:assign, current_assginee_id)) unless bulk_operate
        if current_assginee_id.to_i.zero?
          WebHook.execute(:ticket_hooks, self, action: 'unassign', target_user_id: previous_assginee_id)
        else
          WebHook.execute(:ticket_hooks, self, action: 'assign')
        end
      end
      if previous_changes.slice(*%w[author_id repo_id title description team_id noteable_count state]).present?
        TicketChangeRecord.create(ticket_id: id, action: TicketChangeRecord::UPDATE_RECORD)
      end
      if previous_changes.has_key?(:security_hole)
        previous_value, _ = previous_changes[:security_hole]
        operate_logs.where(state_type: TicketOperateLog::STATE_TYPE[:change_security_hole]).destroy_all if previous_value
      end
    else
      WebHook.execute(:ticket_hooks, self, action: 'delete')
      TicketChangeRecord.create(ticket_id: id, action: TicketChangeRecord::DELETE_RECORD)
    end
  end

  def create_activity_event(status, uid = nil, title = nil)
    EventCreateService.create_activity(self, status, uid, title)
  end

  def add_template_desc
    return if description.present?
    self.description = ticket_type.template if ticket_type.template.present?
  end

  def after_state_change_observer
    if is_closed?
      touch_children_closed_observer
      UserStatistic.ticket_statistics_add(self, :closed)
    end
    if state_was == Ticket::CLOSED_STATE
      UserStatistic.ticket_statistics_add(self, :reduce_closed)
    end
    TicketStatistics.add_statistics(self, changes['state'].join('-'))
  end

  def touch_children_closed_observer
    return unless changes.has_key?(:ticket_state_id) && is_closed?
    return if close_by.is_a?(Ticket)

    descendants = Ticket.where(id: descendant_ids, state: [ Ticket::OPEN_STATE, Ticket::PROGRESSING_STATE ])
    descendants.each do |child_ticket|
      child_ticket.close_by = self
      child_ticket.update!(ticket_state_id: child_ticket.first_closed_state_id, updated_by_id:)
    end
  end

  def init_root_sort_depth_observer
    if parent.present?
      root_id = parent.root_id.zero? ? parent.id : parent.root_id
    else
      root_id = 0
    end
    self.root_id = root_id
    self.depth = parent_id.zero? ? 0 : parent.depth + 1
    self.sort = calculate_sort_observer
  end

  def automatical_schedule_observer
    return if deadline.present? || plan_started_at.present?
    par = parent if parent_id.to_i > 0
    return if par.blank?

    if par.deadline.present?
      self.plan_started_at = Time.now.beginning_of_day
      self.deadline = par.expired? ? Time.now.end_of_day : par.deadline
      return
    end

    parent_milestone = par.milestone if par.milestone_id.to_i > 0
    return if parent_milestone.blank?

    if parent_milestone.due_date.present?
      self.plan_started_at = Time.now.beginning_of_day
      self.deadline = parent_milestone.expired? ? Time.now.end_of_day : parent_milestone.due_date
    end
  end

  def started_finished_date_observer
    return unless state_changed?

    ticket_info_rec = new_record? ? nil : ticket_info
    cannot_modify = ticket_info_rec&.cannot_modify_attrs.to_s.split(',') | (cannot_modify_attrs || [])
    return if (cannot_modify & %w[started_at finished_at]).present?

    self.skip_operate_log_attrs = %w[started_at finished_at]
    self.started_at = Time.now if is_progressing?
    if skip_notify.nil?
      if is_closed? || is_rejected?
        self.started_at ||= Time.now
        self.finished_at = Time.now
      else
        self.finished_at = nil
      end
    end
  end

  def calculate_sort_observer
    return 0 if project_id.zero? && parent_id.zero?
    brother_max_sort + Ticket::DEFAULT_SORT
  end

  def parent_id_changed_handler_observer
    if parent_id.zero?
      self.root_id = 0
      depth_change = -depth
      self.depth = 0
    else
      self.root_id = parent.root_id.zero? ? parent.id : parent.root_id
      depth_change = parent.depth + 1 - depth
      self.depth = parent.depth + 1
    end
    self.sort = calculate_sort_observer

    Ticket.where(id: descendant_ids).update_all("\"depth\" = \"depth\" + #{depth_change}, root_id=#{root_id}")
  end

  def link_ticket_state_check_observer
    return if new_record?
    return unless ticket_state_id_changed?
    return if state_validate?
    raise ActiveRecord::RecordInvalid.new(self)
  end

  def add_attachments_observer
    attachment_id_list = attachment_ids.split(',')
    attach_files = AttachFile.where(id: attachment_id_list, attachable_type: 'Ticket', user_id: updated_by_id)
    attach_files.update_all(attachable_id: id) if attach_files.exists?
    attach_files.each { |file| file.create_ticket_operate_log(:upload) }
  end

  def update_label_ids_observer
    LabelTicketRef.transaction do
      new_label_ids = label_ids.map(&:to_i).uniq
      old_label_id = label_ticket_refs.pluck(:label_id)

      add_label_ids = new_label_ids - old_label_id
      destroy_label_ids = old_label_id - new_label_ids

      if destroy_label_ids.present?
        label_ticket_refs.where(label_id: destroy_label_ids).each do |ref|
          ref.updated_by = updated_by
          ref.updated_through_object = updated_through_object
          ref.skip_operate_log = skip_notify
          ref.destroy
        end
      end

      if add_label_ids.present?
        label_belong = in_team? ? team : repo
        add_label_ids = add_label_ids & label_belong.labels.pluck(:id)
        add_label_ids.each { |lid| label_ticket_refs.create(updated_by:, label_id: lid, updated_through_object:, skip_operate_log: skip_notify) }
      end
    end
  end

  def update_label_names_observer
    LabelTicketRef.transaction do
      new_label_names = label_names.map(&:to_s).uniq
      old_label_names = labels.map(&:name)

      add_label_names = new_label_names - old_label_names
      destroy_label_names = old_label_names - new_label_names

      if destroy_label_names.present?
        label_ticket_refs.joins(:label).where(labels: { name: destroy_label_names }).readonly(false).each do |ref|
          ref.updated_by = updated_by
          ref.updated_through_object = updated_through_object
          ref.destroy
        end
      end

      if add_label_names.present?
        label_belong = in_team? ? team : repo
        add_label_names.each do |label_name|
          lbl = label_belong.labels.find_or_create_by(name: label_name)
          label_ticket_refs.create(updated_by:, label_id: lbl.id, updated_through_object:)
        end
      end
    end
  end

  def update_collaborator_ids_observer
    TicketCollaborator.transaction do
      new_collaborator_ids = collaborator_ids.map(&:to_i).uniq
      old_collaborator_ids = ticket_collaborators.pluck(:user_id)

      add_collaborators_ids = new_collaborator_ids - old_collaborator_ids
      destroy_collaborators_ids = old_collaborator_ids - new_collaborator_ids

      if destroy_collaborators_ids.present?
        ticket_collaborators.where(user_id: destroy_collaborators_ids).each do |c|
          c.current_user_id = updated_by_id
          c.updated_through_object = updated_through_object
          c.destroy
        end
      end

      if add_collaborators_ids.present?
        add_collaborators_ids = can_assignee_users.map(&:id) & add_collaborators_ids
        add_collaborators_ids.each do |uid|
          ticket_collaborators.create(user_id: uid, current_user_id: updated_by_id, updated_through_object:)
        end
      end
    end
  end

  def sync_description_observer
    return if description.nil? && description_json_tmp.nil?

    ticket_desc = TicketDescription.find_or_initialize_by(ticket_id: id)
    ticket_desc.description_type = TicketDescription::DESCRIPTION_MD if new_record?
    ticket_desc.description = description

    if ticket_desc.description_changed? && description_json_tmp.nil?
      ticket_desc.description_type = TicketDescription::DESCRIPTION_MD
    end

    ticket_desc.description_json = description_json_tmp unless description_json_tmp.nil?
    ticket_desc.description_type = description_type_tmp unless description_type_tmp.nil?
    ticket_desc.save!
  end

  def kanban_project_handler_observer
    return unless project_id_changed? || (kanban_column_id.present? && kanban_id.present?)

    if !project_id_changed? && (kanban_column_id.present? && kanban_id.present?)
      check_kanban = KanbanColumn.where(
        team_id:,
        project_id:,
        kanban_id:,
        id: kanban_column_id
      ).exists?
      return unless check_kanban

      ref = KanbanColumnTicketRef.find_or_initialize_by(ticket_id: id)
      ref.kanban_id = kanban_id
      ref.kanban_column_id = kanban_column_id
      ref.operator_id = updated_by&.id
      ref.save!
      return
    end

    children_exists = children.exists?
    if children_exists
      Ticket.where(team_id:, id: descendant_ids).update_all(project_id:)
    end

    old_project = project_id_was.to_i.zero? ? nil : Project.find_by(id: project_id_was)
    prog = project_id.zero? ? nil : project

    if old_project&.is_kanban? && prog&.is_kanban?
      kanban_column_ticket_refs.first&.update(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
      if children_exists
        KanbanColumnTicketRef.where(ticket_id: descendant_ids).each do |ref|
          ref.update(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
        end
      end
      return
    end

    if old_project&.is_kanban? && !prog&.is_kanban?
      ticket_ids = [ id ]
      ticket_ids = ticket_ids + descendant_ids if children_exists
      KanbanColumnTicketRef.where(ticket_id: ticket_ids).destroy_all
      return
    end

    if prog&.is_kanban? && !old_project&.is_kanban?
      kanban_column_ticket_refs.create(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
      if children_exists
        descendant_ids.each do |ticket_id|
          KanbanColumnTicketRef.create(ticket_id:, kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
        end
      end
    end
  end

  def sync_workload_handler_observer
    return unless project_id_changed? || milestone_id_changed? || duration_changed? || assignee_id_changed? || update_estimated_duration.present? || scrum_sprint_id_changed?

    new_record = changes.keys.include?('id') && changes['id'].first.blank?
    return if team_id.zero? && new_record

    estimated_duration = update_estimated_duration || duration.to_i * 60
    return if new_record && estimated_duration.zero?

    if new_record
      Workload.create!(
        target_id: id,
        target_type: 'Ticket',
        team_id: team_id.to_i,
        project_id: project_id.to_i,
        milestone_id: milestone_id.to_i,
        estimated_duration: estimated_duration.to_i,
        left_duration: estimated_duration.to_i,
        user_id: assignee_id.to_i,
        updated_by_id: author_id
      )
      return
    end

    ticket_workload = workload
    return if ticket_workload.blank? && estimated_duration.zero?

    ticket_workload ||= Workload.new(target_id: id, target_type: 'Ticket')
    ticket_workload.team_id = team_id.to_i
    ticket_workload.project_id = project_id.to_i
    ticket_workload.milestone_id = milestone_id.to_i
    ticket_workload.estimated_duration = estimated_duration.to_i
    ticket_workload.left_duration = estimated_duration.to_i if ticket_workload.registered_duration.to_i.zero?
    ticket_workload.user_id = assignee_id.to_i
    ticket_workload.updated_by_id = updated_by_id
    ticket_workload.scrum_sprint_id = scrum_sprint_id.to_i
    ticket_workload.save!
  end

  def sync_cannot_modify_attrs_observer
    return if cannot_modify_attrs.blank?

    ticket_info_rec = TicketInfo.find_or_initialize_by(ticket_id: id)
    ticket_info_rec.cannot_modify_attrs = (ticket_info_rec.cannot_modify_attrs.to_s.split(',') | cannot_modify_attrs).join(',')
    ticket_info_rec.save
  end
end
