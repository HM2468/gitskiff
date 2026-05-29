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

  include TicketTree
  include TicketDependenceLinks
  include TicketLabelSync
  include TicketCollaboratorSync
  include TicketOperateLog

  # ---------------------------------------------------------------------------
  # Priority label sets — used when importing tickets to map strings → integers
  # ---------------------------------------------------------------------------
  ALL_PRIORITY_NULL_VALUES     = %w[None].freeze
  ALL_PRIORITY_TRIVIAL_VALUES  = %w[Trivial P3 Low].freeze
  ALL_PRIORITY_MINOR_VALUES    = %w[Minor P2 Medium].freeze
  ALL_PRIORITY_MAJOR_VALUES    = %w[Major P1 High].freeze
  ALL_PRIORITY_CRITICAL_VALUES = %w[Urgent P0].freeze

  # Priority display option sets (keyed by integer priority level).
  # Team#get_priority_template resolves these via VALID_PRIORITY_OPTIONS.
  PRIORITY_OPTION_1 = { '0' => 'None', '1' => 'Trivial', '2' => 'Minor', '3' => 'Major',  '4' => 'Urgent'  }.freeze
  PRIORITY_OPTION_2 = { '0' => 'None', '1' => 'P3',      '2' => 'P2',    '3' => 'P1',     '4' => 'P0'      }.freeze
  PRIORITY_OPTION_3 = { '0' => 'None', '1' => 'Low',     '2' => 'Medium', '3' => 'High',  '4' => 'Urgent'  }.freeze

  # Top-level pin values — referenced by tickets_helper and filter contexts
  TOP_LEVEL_HIGH   = 3
  TOP_LEVEL_MEDIUM = 2
  TOP_LEVEL_LOW    = 1
  TOP_LEVEL_NONE   = 0
  ALL_TOP_LEVELS   = [ TOP_LEVEL_HIGH, TOP_LEVEL_MEDIUM, TOP_LEVEL_LOW, TOP_LEVEL_NONE ].freeze

  TYPE_IS_TICKET = 0
  TYPE_IS_TASK   = 1

  STATES_AND_ALL    = %w[all open progressing closed rejected].freeze
  STATES            = %w[open progressing closed rejected].freeze
  ALL_STATE         = 'all'
  OPEN_STATE        = 'open'
  CLOSED_STATE      = 'closed'
  REJECTED_STATE    = 'rejected'
  PROGRESSING_STATE = 'progressing'
  ASSIGNEE          = 'assignee'

  STATE_INT = {
    OPEN_STATE        => 40,
    PROGRESSING_STATE => 30,
    CLOSED_STATE      => 20,
    REJECTED_STATE    => 10
  }.with_indifferent_access.freeze

  COUNT_HASH_KEY        = '@ticket_count_hash@:'
  COUNT_GROUP_HASH_KEY  = '@group_ticket_count_hash@:'
  COUNT_GROUP_TICKETS   = '@group_tickets_count@:'

  DEFAULT_SORT = 20

  MAX_CREATE_TICKET_COUNT = 20

  SOURCE_FORM_SCHEMA_WEB = 'form-schema-web'

  attr_accessor :close_by, :label_ids, :label_names, :collaborator_ids, :link_children, :attachment_ids,
                :direction, :ref_type, :ticket_dependence, :schedule, :skip_notify, :bulk_operate,
                :kanban_id, :kanban_column_id, :updated_through_object, :copied_ticket_id,
                :update_estimated_duration, :skip_ticket_type_validate, :ticket_type_exist_or_closed,
                :description_type_tmp, :description_json_tmp, :description, :reopened, :reopened_at
  attr_accessor :skip_operate_log_attrs
  attr_accessor :custom_changes
  attr_accessor :cannot_modify_attrs
  attr_accessor :skip_automation_rule

  delegate :ticket_extra, to: :ticket_info, allow_nil: true
  delegate :description_json, :description_type, to: :ticket_description, allow_nil: true

  alias_attribute :notes_count, :noteable_count

  has_one  :ticket_info,        dependent: :destroy
  has_one  :ticket_description, dependent: :destroy
  has_many :ticket_fields,      through: :ticket_type
  has_many :ticket_fields_types_refs, through: :ticket_type
  has_many :task_assignments, as: :targetable, dependent: :delete_all
  has_many :related_tickets,      through: :related_ticket_tasks, source: :targetable, source_type: 'Ticket'
  has_many :related_ticket_tasks, -> { where(task_type: 'ticketRelatedTicket', targetable_type: 'Ticket') },
           as: :assignmentable, class_name: 'TaskAssignment', dependent: :delete_all
  has_many :related_pr_tasks,     -> { where(task_type: 'relatedticket', assignmentable_type: 'PullRequest') },
           as: :targetable, class_name: 'TaskAssignment', dependent: :delete_all
  has_many :ticket_collaborators, dependent: :delete_all
  has_many :collaborators,  through: :ticket_collaborators, source: :user
  has_many :operate_logs,   as: :target, dependent: :delete_all, inverse_of: :target
  has_many :children,       class_name: :Ticket, foreign_key: :parent_id, dependent: :destroy
  has_many :events,         as: :target, dependent: :delete_all
  has_many :label_ticket_refs,  class_name: 'LabelTicketRef', foreign_key: 'ticket_id', dependent: :delete_all
  has_many :labels,         through: :label_ticket_refs, class_name: 'Label', source: :label
  has_many :pre_link_refs,       class_name: 'TicketDependence', foreign_key: 'latter_ticket_id', dependent: :delete_all
  has_many :pre_tickets,         -> { where('tickets.id = ticket_dependences.ticket_id') },
           through: :pre_link_refs, class_name: 'Ticket', source: :pre_ticket
  has_many :latter_link_refs,    class_name: 'TicketDependence', foreign_key: 'pre_ticket_id', dependent: :delete_all
  has_many :latter_tickets,      -> { where('tickets.id = ticket_dependences.ticket_id') },
           through: :latter_link_refs, class_name: 'Ticket', source: :latter_ticket
  has_many :dependence_link_refs, class_name: 'TicketDependence', foreign_key: 'ticket_id'
  has_many :link_tickets,        -> { where('tickets.id = ticket_dependences.target_id') },
           through: :dependence_link_refs, class_name: 'Ticket', source: :target_ticket
  has_many :ticket_collections,  dependent: :delete_all
  has_many :kanban_column_ticket_refs, dependent: :delete_all
  has_many :migrate_ticket_refs, dependent: :destroy
  has_many :automation_event_logs, as: :event_source
  has_many :ticket_doc_node_refs, dependent: :delete_all
  has_many :ticket_extras, foreign_key: :ticket_id, class_name: 'TicketExtra', dependent: :delete_all
  has_many :ticket_versions, dependent: :delete_all

  belongs_to :ticket_type
  belongs_to :ticket_state
  belongs_to :project
  belongs_to :milestone
  belongs_to :root_ticket, class_name: :Ticket, foreign_key: :root_id

  before_validation :set_default_values

  before_destroy :check_action_other_than_the_creator, prepend: true

  after_commit :dispatch_automation_events

  validates_each :plan_started_at, :deadline do |record, attr, value|
    if value.present? && (value.year <= 1900 || 1900 + 0xffff <= value.year)
      record.errors.add(attr, :not_in_range)
    end
  end
  validates :branch, length: { maximum: 191 }
  validates :description, length: { maximum: 65535, message: :ticket_text_is_to_long }

  validate :assigned_validate,                          if: -> { skip_notify.nil? }
  validate :ticket_type_validate
  validate :milestone_validate
  validate :ticket_type_state_validate
  validate :parent_validate
  validate :duration_validate
  validate :branch_validate
  validate :validate_scrum_sprint_project
  validate :validate_scrum_version_project
  validate :validate_kanban_project
  validate :validate_migrate_ticket_setting_state,      if: -> { ticket_type_id_changed? }
  validate :validate_migrate_ticket_state,              if: -> { ticket_state_id_changed? }
  validate :project_block_because_change_category_validate
  validate :schedule_validate,       on: :update,      if: -> { deadline_changed? || plan_started_at_changed? }
  validate :project_validate,        on: :update
  validate :workflow_validate,       on: :update,      if: -> { ticket_state_id_changed? }
  validate :collaborator_validate
  validate :ticket_type_status_validate
  validate :validate_started_at_and_finished_at
  validates_with ProjectValidator
  validates_with TicketFieldValidator, on: :create
  validates_with TicketFieldValidator, on: :update

  before_create :on_ticket_before_create
  before_save   :on_ticket_before_save
  after_create  :on_ticket_after_create
  after_update  :on_ticket_after_update
  after_save    :on_ticket_after_save
  after_destroy :on_ticket_after_destroy
  after_commit  :on_ticket_commit
  after_save    :sync_value_stream

  scope :cared,               ->(user) { where('tickets.assignee_id = :user OR tickets.author_id = :user', user: user.id) }
  scope :assigned,            ->(user) { where(assignee_id: user) }
  scope :authored,            ->(user) { where(author_id: user) }
  scope :recent,              -> { order('tickets.created_at DESC') }
  scope :no_assigned,         -> { where(assignee_id: 0) }
  scope :opened,              -> { where(state_int: STATE_INT[OPEN_STATE]) }
  scope :closed,              -> { where(state_int: STATE_INT[CLOSED_STATE]) }
  scope :is_rejected,         -> { where(state_int: STATE_INT[REJECTED_STATE]) }
  scope :progressing,         -> { where(state_int: STATE_INT[PROGRESSING_STATE]) }
  scope :not_finished,        -> { where(state_int: [ STATE_INT[OPEN_STATE], STATE_INT[PROGRESSING_STATE] ]) }
  scope :default_state,       -> { where(ticket_state_id: TicketState.default_state_ids) }
  scope :not_in_team,         -> { where(team_id: 0) }
  scope :not_security_hole,   -> { where(security_hole: false) }
  scope :security_hole,       -> { where(security_hole: true) }
  scope :overdue_tickets,     -> { where('"tickets".deadline < ?', Time.current) }
  scope :filter_security_for_anonymity, ->(_user = nil) { where(security_hole: false) }
  scope :filter_security_for_visitor,   ->(user) {
    where('"tickets".author_id = :author_id or "tickets".security_hole = :security_hole',
          { author_id: user.id, security_hole: false })
  }
  scope :not_internal_repo, -> {
    joins('INNER JOIN repos ON repos.id = tickets.repo_id')
      .where('tickets.team_id = ? OR repos.visibility = ?', 0, 'public')
  }

  class << self
    def ticket_url_attr_accessible
      %w[title description]
    end

    def format_duration(duration)
      return 0 if duration.blank? || duration.zero?
      duration % 1 > 0 ? duration : duration.to_i
    end

    def tagged_with_labels(labels)
      joins('INNER JOIN "label_ticket_refs" ON "label_ticket_refs"."ticket_id" = "tickets"."id"
             INNER JOIN "labels" ON "labels"."id" = "label_ticket_refs"."label_id"')
        .where(labels: { name: labels })
    end

    def tagged_with_label_ids(ids)
      ids = ids.is_a?(Array) ? ids : ids.split(',')
      joins(:label_ticket_refs).where('label_ticket_refs.label_id IN (?)', ids.take(20))
    end

    def fuzzy_search(keyword)
      keyword = keyword.to_s.strip
      where('"tickets".ident LIKE :ident OR "tickets".title LIKE :title',
            ident: "#{keyword.sub(/^#/, '')}%", title: "%#{keyword}%")
    end

    def team_fuzzy_search(keyword)
      fuzzy_search(keyword)
    end

    def init_sort(ticket_ids = [], starting_sort)
      return if ticket_ids.blank?

      when_clauses  = ticket_ids.each_with_index.map { |id, i| " WHEN #{id} THEN #{(i + 1) * 20 + starting_sort.to_i}" }.join
      id_list       = ticket_ids.join(',')
      ActiveRecord::Base.connection.execute(
        "UPDATE \"tickets\" SET \"sort\" = CASE \"id\" #{when_clauses} END WHERE id IN (#{id_list})"
      )
    end

    def my_ticket_ids(current_user)
      return [] if current_user.blank?

      ticket_ids  = where(author_id: current_user.id).pluck(:id)
      ticket_ids += where(assignee_id: current_user.id).pluck(:id)
      ticket_ids += joins(:ticket_collaborators).where(ticket_collaborators: { user_id: current_user.id }).pluck(:id)
      ticket_ids.uniq
    end
  end

  # ---------------------------------------------------------------------------
  # Description — stored in the associated TicketDescription record
  # ---------------------------------------------------------------------------

  def body
    description
  end

  def description
    @description ||= ticket_description&.description
  end

  def description=(desc)
    ticket_desc = ticket_description || TicketDescription.new(ticket_id: id)
    ticket_desc.description = desc
    self.custom_changes ||= {}
    self.custom_changes['description'] = ticket_desc.changes['description'] if ticket_desc.description_changed?
    @description = desc
  end

  def description_changed?
    custom_changes&.key?('description') || false
  end

  def changes
    super.present? ? super.merge(custom_changes || {}) : (custom_changes || {})
  end

  def previous_changes
    super.present? ? super.merge(custom_changes || {}) : (custom_changes || {})
  end

  # ---------------------------------------------------------------------------
  # State helpers
  # ---------------------------------------------------------------------------

  def state_category
    STATE_INT.invert[state_int]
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

  def not_finished?
    [ OPEN_STATE, PROGRESSING_STATE ].include?(state)
  end

  def expired?
    deadline < Time.now
  end

  # Returns a compact string describing the current ticket state for activity events.
  def state_display_message
    title = ticket_state.to_text
    "system:#{ticket_state.is_system_state?}|#{ticket_state.icon}|#{ticket_state.color}|#{title}"
  end

  # ---------------------------------------------------------------------------
  # Ticket type helpers
  # ---------------------------------------------------------------------------

  def task?
    ticket_type_id == TicketType.task_id
  end

  def source_form_schema_web?
    source == SOURCE_FORM_SCHEMA_WEB
  end

  def first_open_state_id      = ticket_type.first_open_state_id
  def first_closed_state_id    = ticket_type.first_closed_state_id
  def first_progressing_state_id = ticket_type.first_progressing_state_id
  def closed_state_ids         = ticket_type.closed_state_ids
  def rejected_state_ids       = ticket_type.rejected_state_ids
  def progressing_state_ids    = ticket_type.progressing_state_ids

  def in_team?
    team_id.present? && team_id > 0 && team.present?
  end

  def in_repo?
    repo_id.present? && repo_id != 0
  end

  def in_project?
    !project_id.to_i.zero?
  end

  def saved?
    id && persisted?
  end

  def migrating?
    MigrateTicketSetting.find_by(team_id:, state: MigrateTicketSetting::MIGRATING, source_type_id: ticket_type_id).present?
  end

  def migrate_ticket_key
    "migrate_ticket_id:#{id}"
  end

  def biz_attribute_keys
    keys = attributes.keys
    return keys if project.blank?

    case project.category
    when Project::SCRUM    then keys - %w[milestone_id]
    when Project::STANDARD then keys - %w[scrum_sprint_id scrum_version_id]
    else keys
    end
  end

  def star_by?(user)
    return false unless user
    TicketCollection.exists?(ticket_id: id, user_id: user.id)
  end

  # ---------------------------------------------------------------------------
  # Assignee / collaborator visibility
  # ---------------------------------------------------------------------------

  def assignable_users
    @assignable_users ||= begin
      return public_assignable_users if team.blank?

      users    = []
      assigneer = assignee
      if assignee_id_changed?
        old_assignee = User.find_by_id(assignee_id_was)
        if old_assignee.present? && (old_assignee.is_team_member_history?(team_id) ||
           team.users_with_cache.none? { |u| u.id == old_assignee.id })
          assigneer = old_assignee
        end
      end

      ([ assigneer, author ] + collaborators).each do |user|
        next if user.blank? || users.include?(user)
        users << user if user.is_team_member_history?(team_id)
      end

      author_ids    = notes.pluck(:author_id).uniq
      comment_users = User.where(id: author_ids).select do |user|
        next if users.include?(user)
        team.users_with_cache.none? { |u| u.id == user.id } || user.is_team_member_history?(team_id)
      end

      result = users + comment_users
      result.blank? ? User.none : result
    end
  end

  def public_assignable_users
    author_ids = notes.pluck(:author_id).uniq
    User.where(id: author_ids + [ author_id ])
  end

  def can_assignee_users
    assignable_users
  end

  def participant_ids
    ids = [ author_id ]
    ids += collaborators.pluck(:user_id)
    ids.push(assignee_id) if assignee_id.present?
    ids
  end

  # ---------------------------------------------------------------------------
  # Custom fields sync
  # ---------------------------------------------------------------------------

  def extra_sync_info
    fields = ticket_fields.where(is_system: false)
    extras = fields.filter_map do |field|
      res = ticket_extras.where(ticket_field_id: field.id)
      next unless res.exists?

      value = case field.field_type
              when 'single_line'    then res.pluck(:value_string).join(',')
              when 'date_select'    then res.pluck(:value_date).join(',')
              when 'multiline_text' then res.pluck(:value_text).join(',')
              when 'float_input'    then res.pluck(:value_float).join(',')
              when 'int_input', 'mono_select', 'multi_select', 'radio', 'checkbox',
                   'multiple_choice_member_type', 'radio_member_type'
                then res.pluck(:value_int).join(',')
              end
      { ticket_field: field.id, value: }
    end

    ticket_info_rec = TicketInfo.find_or_create_by(ticket_id: id)
    ticket_info_rec.update(ticket_extra: extras.to_json)
  end

  # ---------------------------------------------------------------------------
  # Labels (with cache)
  # ---------------------------------------------------------------------------

  def labels
    ns = association(:labels)
    ns.target = labels_with_cache unless ns.loaded?
    super
  end

  def labels_with_cache
    LabelTicketRef.labels_with_cache(self)
  end

  # ---------------------------------------------------------------------------
  # PR / commit relations
  # ---------------------------------------------------------------------------

  def related_pullrequest
    @related_pullrequest ||= TaskAssignment.where(
      targetable_id:   id,
      targetable_type: 'Ticket',
      task_type:       'relatedticket',
      assignmentable_type: 'PullRequest'
    ).first&.assignmentable
  end

  def pull_requests
    @pull_requests ||= PullRequest
      .joins("JOIN task_assignments ON task_assignments.assignmentable_id = pull_requests.id AND task_assignments.assignmentable_type = 'PullRequest'")
      .joins("JOIN tickets ON tickets.id = task_assignments.targetable_id AND task_assignments.targetable_type = 'Ticket' AND task_assignments.task_type = 'relatedticket'")
      .where(tickets: { id: })
  end

  def close_by_pull_request(pullrequest)
    Ticket.transaction(requires_new: true) do
      self.updated_by = pullrequest.author
      self.close_by   = pullrequest
      update!(ticket_state_id: first_closed_state_id, updated_by_id: pullrequest.author_id)
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  end

  # ---------------------------------------------------------------------------
  # Presentation helpers
  # ---------------------------------------------------------------------------

  def linked_title
    path = team ? ProUrl.ticket(self) : Gitskiff::Application.routes.url_helpers.repo_ticket_path(repo, self)
    ActionController::Base.helpers.link_to("##{ident} #{truncated_title(14)}", path)
  end

  def truncated_title(max_length)
    max_length = max_length.to_i
    return title if max_length.zero?
    title.length > max_length + 2 ? "#{title.slice(0..max_length)}..." : title
  end

  def branch_name
    branch.present? ? branch.to_s.split('/', 3)[2] : nil
  end

  def delete_attributes
    html_url = if in_repo?
                 repo ? repo_ticket_url(repo, self) : ''
               else
                 team ? ProUrl.ticket(self) : ''
               end
    attributes.merge(
      'html_url'        => html_url,
      'label_ids'       => labels.map(&:id),
      'collaborator_ids' => collaborator_ids,
      'comments'        => notes_count,
      'bulk_operate'    => bulk_operate
    )
  end

  # ---------------------------------------------------------------------------
  # Automation label helpers
  # ---------------------------------------------------------------------------

  def automation_collaborator_ids
    ticket_collaborators.pluck(:user_id)
  end

  def automation_label_ids
    labels.pluck(:id)
  end

  # ---------------------------------------------------------------------------
  # Ticket type / state checks
  # ---------------------------------------------------------------------------

  def has_ticket_state?(ticket_state_id)
    return false if ticket_state_id.blank?
    ticket_type.ticket_states.where(id: ticket_state_id).exists?
  end

  def has_ticket_type?(ticket_type_id)
    if in_team?
      team.ticket_types.where(id: ticket_type_id).exists?
    else
      TicketType.default_types.where(id: ticket_type_id).exists?
    end
  end

  def has_system_field?(field_name)
    ticket_fields.any? { |f| f.name == field_name && TicketField::SYSTEM_FIELD_KEYS.include?(f.name) }
  end

  def fill_ticket_type_category(category)
    category = resolve_category_string(category)
    return unless category.present?

    default_ticket_type = if project_id.positive?
                            project.ticket_types.where(category:)
                                   .where(ticket_type_project_settings: { is_defaulted: true }).first
                          else
                            team.ticket_types.where(category:).order(:serial).first
                          end

    return unless default_ticket_type.present?

    default_ticket_state = default_ticket_type.ticket_states.first
    return if default_ticket_state.blank?

    self.ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[default_ticket_type.category]
    self.ticket_type_id       = default_ticket_type.id
    self.ticket_state_id      = default_ticket_state.id
  end

  def cancel_assigned(user)
    collaborator = ticket_collaborators.find_by_user_id(user.id)
    collaborator.destroy if collaborator.present?
    update(assignee_id: 0) if user.id == assignee_id
  end

  # Counter key helper used by Redis daily counters
  def incr_or_init_redis_key_everyday(key, day_num = 1.day)
    return if source == 'system-team'

    if Rails.cache.fetch(key)
      Rails.cache.incr(key)
    else
      ex_at = (Date.today.to_time + day_num).to_i - Time.now.to_i
      Rails.cache.setex(key, ex_at, 1)
    end
  end

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------

  def assigned_validate
    self.assignee_id ||= 0
    return unless assignee_id_changed?
    return if assignee_id == 0

    in_visitors = assignable_users.any? { |u| u.id == assignee_id }
    if team.present?
      errors.add(:assignee_id, :not_in_team) unless team.team_members.exists?(user_id: assignee_id) || in_visitors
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

  def ticket_type_category_validate(category)
    return unless (parent_category = parent&.ticket_type_category).present?

    if parent_category == TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::FEATURE]
      unless [ TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::FEATURE],
               TicketType::TICKET_TYPE_CATEGORY_MAPS[TicketType::TASK] ].include?(category)
        errors.add(:ticket_type_id, 'Child ticket type must be a requirement or task when the parent is a feature')
      end
    elsif category != parent_category
      errors.add(:ticket_type_id, 'Child ticket type must match the parent ticket type')
    end
  end

  def ticket_type_state_validate
    if new_record?
      unless has_ticket_type?(ticket_type_id)
        self.ticket_type_id = in_team? ? team.default_type.id : TicketType.task_id
      end
      self.ticket_state_id = first_open_state_id unless has_ticket_state?(ticket_state_id)
    else
      if ticket_type_id_changed?
        return errors.add(:ticket_type_id, :not_in_team) unless has_ticket_type?(ticket_type_id)
        if ticket_versions.exists? && ticket_type.category != TicketType::FEATURE
          return errors.add(:base, 'Cannot change a ticket with linked versions to a defect or task type')
        end
        self.ticket_state_id = first_open_state_id unless has_ticket_state?(ticket_state_id)
      elsif ticket_state_id_changed? && !has_ticket_state?(ticket_state_id)
        errors.add(:ticket_state_id, :not_belong_ticket_type)
      end
    end
  end

  def ticket_type_validate
    return if skip_ticket_type_validate

    ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[ticket_type.category].to_i
    ticket_type_category_validate(ticket_type_category) if parent_id_changed?

    if ticket_type_id_changed? && Rails.cache.get("migrate_ticket_id:#{id}").nil?
      return if new_record?
      return if parent_id.zero? && !has_children?

      prev_ticket_type_id, _  = changes[:ticket_type_id]
      prev_ticket_type        = TicketType.find_by(id: prev_ticket_type_id)
      return unless prev_ticket_type.present?

      prev_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[prev_ticket_type.category].to_i
      errors.add(:base, :not_allow_edit_ticket_type_category) if prev_category != ticket_type_category
    end
  end

  def parent_validate
    self.parent_id ||= 0
    return unless parent_id_changed?

    errors.add(:parent_id, :self_is_parent) if parent_id == id
    return self.parent_id = 0 unless in_team?

    self.parent_id = 0 unless parent.present? && updated_by.can?(:read_ticket, parent)
    errors.add(:parent_id, :is_descendant_relation) if descendant_ids.include?(parent_id)
  end

  def duration_validate
    self.duration = 0 if duration.to_i > 600_000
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
    return if plan_started_at.blank? || deadline.blank?
    return errors.add(:schedule, :wrong_around) if plan_started_at.end_of_day > deadline.end_of_day

    dependence_link_refs.where(ref_type: TicketDependence::DEPENDENCE_TYPE).includes(:pre_ticket, :latter_ticket).each do |dep|
      target_ticket, direction = dep.pre_ticket_id == id ? [ dep.latter_ticket, TicketDependence::LATTER ] : [ dep.pre_ticket, TicketDependence::PRE ]
      return false unless link_ticket_schedule_check?(target_ticket, dep.ref_type, direction)
    end
  end

  def validate_kanban_project
    return unless project_id_changed? || (kanban_id.present? && kanban_column_id.present?)
    return if project_id&.zero?
    return unless project&.is_kanban?

    unless kanban_id.present? && kanban_column_id.present? &&
           project.kanban_columns.where(kanban_id:, id: kanban_column_id).exists?
      errors.add(:base, 'The Kanban column does not belong to the associated repo')
    end
  end

  def project_block_because_change_category_validate
    return unless project_id_changed? || milestone_id_changed?

    old_project_id, new_project_id = changes[:project_id]
    m_project_id = milestone_id.to_i.zero? ? nil : milestone&.project_id

    changing = ->(p_id) { Project.change_category_doing?(team_id, p_id) }

    if changing.(old_project_id) || changing.(new_project_id) || changing.(m_project_id) ||
       Milestone.lock_by_project?(team_id, milestone_id)
      errors.add(:base, 'Cannot modify resources while the repo type change is in progress')
    end
  end

  def project_validate
    return unless project_id_changed?
    return if project_id_was == 0
    return unless parent_id > 0

    unless parent.project_id == project_id
      errors.add(:base, 'Cannot change the associated repo when the ticket has a parent or sibling tickets')
    end
  end

  def workflow_validate
    return true if team_id.zero?
    return true if ticket_type_id_changed?

    is_team_admin    = -> { !!updated_by&.team_member(team)&.is_admin? }
    is_project_admin = -> { project_id > 0 && !!project&.is_assignee?(updated_by&.id) }
    return true if is_team_admin.call || is_project_admin.call

    old_state_id, new_state_id = ticket_state_id_change
    ref      = ticket_type.ticket_type_state_refs.find_by(ticket_state_id: old_state_id)
    workflow = ticket_type.workflows.find_by(state_id: old_state_id, next_state_id: new_state_id)
    new_state = TicketState.find_by(id: new_state_id)

    return true if ref&.state_to_any? && workflow.blank?

    unless ref&.state_to_any? || workflow.present?
      if new_state
        errors.add(:base, "Cannot transition to '%{state}' due to workflow state restrictions" % { state: new_state.i18n_title })
      end
      return false
    end

    return true if close_by.is_a?(Ticket)
    return true unless workflow&.workflow_auths&.exists?

    if updated_by.blank?
      errors.add(:base, "Cannot transition to '%{state}' — no permission configured in the workflow" % { state: new_state&.title })
      return false
    end

    updated_role = []
    updated_role << WorkflowAuth::TICKET_CREATOR     if updated_by.id == author_id
    updated_role << WorkflowAuth::TICKET_ASSIGNEE    if updated_by.id == assignee_id
    updated_role << WorkflowAuth::TICKET_COLLABORATOR if ticket_collaborators.where(user_id: updated_by.id).exists?
    return true if workflow.workflow_auths.where(auth_type: updated_role, auth_id: 0).exists?

    role_id = team.all_team_members.find_by(user_id: updated_by.id)&.role_id
    unless workflow.workflow_auths.where(auth_type: WorkflowAuth::TEAM_ROLE, auth_id: role_id).exists?
      errors.add(:base, "Cannot transition to '%{state}' — your role does not have permission in the workflow" % { state: new_state&.title })
    end
  end

  def collaborator_validate
    old_ids = ticket_collaborators.pluck(:user_id)
    new_ids = (collaborator_ids || []).map(&:to_i) - old_ids - [ 0 ]
    return if new_ids.blank?

    allowed_ids = can_assignee_users.map(&:id)
    User.where(id: new_ids).each do |user|
      errors.add(:base, "User '%{name}' does not have permission to be a collaborator" % { name: user.name }) unless allowed_ids.include?(user.id)
    end
    errors.add(:base, 'The assignee and collaborator cannot be the same person') if new_ids.include?(assignee_id)
  end

  def ticket_type_status_validate
    return if project_id_changed? && project_id == 0 && !ticket_type_id_changed?
    return if ticket_type_exist_or_closed
    return unless new_record? || ticket_type_id_changed? || project_id_changed?
    return if team.blank?

    ticket_type = team.ticket_types.find_by(id: ticket_type_id)
    return errors.add(:base, "Ticket type (id=#{ticket_type_id}) does not exist in this team") unless ticket_type

    unless ticket_type.state?
      self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_CLOSED
      return errors.add(:base, "Ticket type '#{ticket_type.i18n_title}' has been closed in this team")
    end

    if project_id > 0
      setting = ticket_type.ticket_type_project_settings.find_by(team_id:, project_id:)
      unless setting
        self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_NOT_EXIST
        return errors.add(:base, "Ticket type '#{ticket_type.i18n_title}' does not exist in repo '#{project.name}'")
      end
      unless setting.state?
        self.ticket_type_exist_or_closed = TicketType::TICKET_TYPE_CLOSED
        errors.add(:base, "Ticket type '#{ticket_type.i18n_title}' has been closed in repo '#{project.name}'")
      end
    end
  end

  def validate_migrate_ticket_setting_state
    return if Rails.cache.get(migrate_ticket_key).to_i == 1

    migrating = MigrateTicketSetting.find_by(team_id:, source_type_id: ticket_type_id_change, state: MigrateTicketSetting::MIGRATING)
    errors.add(:base, 'This ticket type is currently being migrated and cannot be edited') if migrating.present?
  end

  def validate_migrate_ticket_state
    locked_states = Rails.cache.read(::TicketTypes::StateMigrate.cache_key_for_lock(ticket_type_id))
    return unless locked_states.present?

    if locked_states[:source_state_id] == ticket_state_id
      errors.add(:base, 'This ticket status is being migrated — switching to or creating tickets with this status is not allowed')
    end
  end

  def validate_started_at_and_finished_at
    self.cannot_modify_attrs ||= []
    changed_time_attrs = changes.keys & %w[started_at finished_at]
    return if changed_time_attrs.blank?

    self.cannot_modify_attrs = changed_time_attrs
    return unless started_at.present? && finished_at.present?
    return if started_at <= finished_at

    errors.add(:base, 'Actual start time cannot be later than actual completion time')
  end

  private

  def set_default_values
    self.project_id      = 0 if project_id.nil?
    self.scrum_sprint_id = 0 if scrum_sprint_id.nil?
    self.scrum_version_id = 0 if scrum_version_id.nil?
  end

  def check_action_other_than_the_creator
    if contain_action_other_than_the_creator?
      errors.add(:base, 'This ticket has other participants and cannot be deleted. Contact the repo owner or admin if deletion is required.')
      false
    end
  end

  def contain_action_other_than_the_creator?
    false
  end

  def sync_value_stream
    return unless project_id_changed? || scrum_sprint_id_changed? || milestone_id_changed? ||
                  repo_id_changed? || ticket_state_id_changed?

    stream = TicketValueStream.find_or_initialize_by(ticket_id: id, ticket_state_id:)
    attrs = {
      team_id:, state_int:, project_id:, scrum_sprint_id:, milestone_id:, repo_id:,
      updated_by_id: Gitskiff::SafeRequestStore.store[:current_user]&.id || updated_by_id || author_id
    }
    attrs[:changed_at] = Time.current if ticket_state_id_changed? || stream.changed_at.blank?
    stream.update(attrs)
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
      field_changes = previous_changes.slice(*Automation::EventHandlers::UpdatedTicketField::TICKET_ATTRIBUTES)
      field_changes['description'] = [ 'old', 'new' ] if field_changes.key?('description')

      if field_changes.present?
        event_params[:event_source_changes] = field_changes
        ::Automation::EventDispatcher.call('updated_ticket_field', self, event_params)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Callbacks — before_create
  # ---------------------------------------------------------------------------

  def on_ticket_before_create
    add_template_desc if parent_id.to_i > 0
    init_root_sort_depth
    auto_schedule_from_parent
  end

  def add_template_desc
    return if description.present?
    self.description = ticket_type.template if ticket_type.template.present?
  end

  def init_root_sort_depth
    self.root_id = parent.present? ? (parent.root_id.zero? ? parent.id : parent.root_id) : 0
    self.depth   = parent_id.zero? ? 0 : parent.depth + 1
    self.sort    = calculate_sort
  end

  def auto_schedule_from_parent
    return if deadline.present? || plan_started_at.present?

    par = parent_id.to_i > 0 ? parent : nil
    return if par.blank?

    if par.deadline.present?
      self.plan_started_at = Time.now.beginning_of_day
      self.deadline = par.expired? ? Time.now.end_of_day : par.deadline
      return
    end

    parent_milestone = par.milestone_id.to_i > 0 ? par.milestone : nil
    return unless parent_milestone&.due_date.present?

    self.plan_started_at = Time.now.beginning_of_day
    self.deadline = parent_milestone.expired? ? Time.now.end_of_day : parent_milestone.due_date
  end

  # ---------------------------------------------------------------------------
  # Callbacks — before_save
  # ---------------------------------------------------------------------------

  def on_ticket_before_save
    self.title       = title.is_a?(String) ? title[0..191] : title
    self.description = description.is_a?(String) ? description[0..65535] : description
    self.deadline    = deadline.try(:end_of_day)

    if ticket_type_id_changed? && ticket_versions.exists?
      if TicketType.find_by(id: ticket_type_id)&.category != TicketType::FEATURE
        self.ticket_type_id = ticket_type_id_was
      end
    end

    if new_record? || ticket_state_id_changed? || ticket_type_id_changed?
      self.ticket_type_category = TicketType::TICKET_TYPE_CATEGORY_MAPS[ticket_type.category].to_i
      self.state = derive_state_string
      self.state_int = STATE_INT[state]
      validate_dependence_state_on_save
    end

    self.top_level = 0 if is_closed? || is_rejected?
    self.priority  ||= 0
    self.branch = nil if branch == '' || (persisted? && repo_id_changed?)

    sync_started_finished_dates

    if project_id_changed? && project_id.positive? &&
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
      self.scrum_sprint_id  = 0
    end

    self.sort = calculate_sort if project_id_changed? && parent_id.zero?

    if new_record? && parent_id.positive? && scrum_sprint_id.to_i.zero?
      self.scrum_sprint_id = parent&.scrum_sprint_id.to_i
    end

    if scrum_sprint_id != 0 && plan_started_at.blank? && deadline.blank?
      self.plan_started_at = scrum_sprint.started_at
      self.deadline        = scrum_sprint.finished_at
    end

    handle_parent_id_change if parent_id_changed?

    if scrum_sprint_id != 0 && project_id_changed? && project_id_was != 0
      self.scrum_sprint_id = 0 if project_id == 0 || scrum_sprint&.project_id != project_id
    end

    if scrum_version_id != 0 && project_id_changed? && project_id_was != 0
      self.scrum_version_id = 0 if project_id == 0 || scrum_version&.project_id != project_id
    end
  end

  def derive_state_string
    if closed_state_ids.include?(ticket_state_id)      then CLOSED_STATE
    elsif rejected_state_ids.include?(ticket_state_id) then REJECTED_STATE
    elsif progressing_state_ids.include?(ticket_state_id) then PROGRESSING_STATE
    else OPEN_STATE
    end
  end

  def validate_dependence_state_on_save
    return if new_record?
    return unless ticket_state_id_changed?
    return if dependency_state_valid?

    raise ActiveRecord::RecordInvalid.new(self)
  end

  def sync_started_finished_dates
    return unless state_changed?

    ticket_info_rec   = new_record? ? nil : ticket_info
    locked_attrs      = ticket_info_rec&.cannot_modify_attrs.to_s.split(',') | (cannot_modify_attrs || [])
    return if (locked_attrs & %w[started_at finished_at]).present?

    self.skip_operate_log_attrs = %w[started_at finished_at]
    self.started_at = Time.now if is_progressing?

    if skip_notify.nil?
      if is_closed? || is_rejected?
        self.started_at  ||= Time.now
        self.finished_at = Time.now
      else
        self.finished_at = nil
      end
    end
  end

  def calculate_sort
    return 0 if project_id.zero? && parent_id.zero?
    sibling_max_sort + DEFAULT_SORT
  end

  def handle_parent_id_change
    if parent_id.zero?
      self.root_id     = 0
      depth_change     = -depth
      self.depth       = 0
    else
      self.root_id     = parent.root_id.zero? ? parent.id : parent.root_id
      depth_change     = parent.depth + 1 - depth
      self.depth       = parent.depth + 1
    end
    self.sort = calculate_sort

    Ticket.where(id: descendant_ids).update_all("\"depth\" = \"depth\" + #{depth_change}, root_id=#{root_id}")
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_create
  # ---------------------------------------------------------------------------

  def on_ticket_after_create
    invalidate_count_caches

    UserStatistic.ticket_statistics_add(self, :create)
    TicketStatistics.add_statistics(self, changes['state'].join('-')) if changes['state']

    create_activity_event(Event::CREATED, nil, state_display_message)
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_update
  # ---------------------------------------------------------------------------

  def on_ticket_after_update
    keys = count_cache_keys + [ "@ticket_assignee@:#{id}", "@ticket_milestone@:#{id}" ]
    Rails.cache.delete_multi(keys)

    notes.update_all(repo_id:) if repo_id_changed?

    handle_state_change if state_changed?

    if link_children.present?
      # link_children handling delegated to subclasses if needed
    end

    if assignee_id_changed? && assignee_id.to_i > 0 && assignee_id_was.to_i > 0 &&
       assignee_id_was == updated_by_id
      add_collaborator(assignee_id_was)
    end

    create_activity_event(Event::CHANGED_STATE, nil, state_display_message) if ticket_state_id_changed?
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_save
  # ---------------------------------------------------------------------------

  def on_ticket_after_save
    add_operate_log_with(updated_through_object)

    if copied_ticket_id.present? && (copied = team.tickets.find_by(id: copied_ticket_id))
      operate_logs.create(
        state_type:         TicketOperateLog::STATE_TYPE[:copy_ticket],
        after_change_value: copied.ident,
        user_id:            updated_by&.id
      )
      copied.operate_logs.create(
        state_type:         TicketOperateLog::STATE_TYPE[:ticket_copied],
        after_change_value: ident,
        user_id:            updated_by&.id
      )
    end

    is_new = changes.keys.include?('id') && changes['id'].first.blank?
    add_attachments(attachment_ids) if is_new && attachment_ids.present?

    if label_ids.is_a?(Array)
      sync_label_ids
    elsif label_names.is_a?(Array)
      sync_label_names
    end

    sync_collaborator_ids if collaborator_ids.is_a?(Array)

    sync_description
    handle_kanban_project
    persist_cannot_modify_attrs
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_destroy
  # ---------------------------------------------------------------------------

  def on_ticket_after_destroy
    keys = count_cache_keys + [ "@ticket_assignee@:#{id}", "@ticket_milestone@:#{id}" ]
    Rails.cache.delete_multi(keys)

    UserNotification.where(target_type: 'Ticket', target_id: id.to_s).delete_all
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_commit
  # ---------------------------------------------------------------------------

  def on_ticket_commit
    gen_params = ->(action, assignee = nil) {
      { action:, actor: updated_by_id, target_id: id }
        .merge(assignee.nil? ? {} : { assignee_id: assignee })
    }

    if transaction_include_any_action?([ :create ])
      NotificationWorker.perform_async(:ticket, gen_params.(:new)) unless skip_notify
      WebHook.execute(:ticket_hooks, self, action: 'open') unless skip_notify

    elsif transaction_include_any_action?([ :update ])
      if previous_changes.has_key?(:ticket_state_id)
        NotificationWorker.perform_async(:ticket, gen_params.(:state_change)) unless bulk_operate
        WebHook.execute(:ticket_hooks, self, action: 'state_change')
      end

      if previous_changes.has_key?(:assignee_id)
        prev_id, curr_id = previous_changes[:assignee_id]
        NotificationWorker.perform_async(:ticket, gen_params.(:assign, curr_id)) unless bulk_operate
        if curr_id.to_i.zero?
          WebHook.execute(:ticket_hooks, self, action: 'unassign', target_user_id: prev_id)
        else
          WebHook.execute(:ticket_hooks, self, action: 'assign')
        end
      end

      if previous_changes.slice(*%w[author_id repo_id title description team_id noteable_count state]).present?
        TicketChangeRecord.create(ticket_id: id, action: TicketChangeRecord::UPDATE_RECORD)
      end

      if previous_changes.has_key?(:security_hole)
        prev_value, _ = previous_changes[:security_hole]
        operate_logs.where(state_type: TicketOperateLog::STATE_TYPE[:change_security_hole]).destroy_all if prev_value
      end
    else
      WebHook.execute(:ticket_hooks, self, action: 'delete')
      TicketChangeRecord.create(ticket_id: id, action: TicketChangeRecord::DELETE_RECORD)
    end
  end

  # ---------------------------------------------------------------------------
  # State change side-effects
  # ---------------------------------------------------------------------------

  def handle_state_change
    if is_closed?
      close_open_children
      UserStatistic.ticket_statistics_add(self, :closed)
    end
    UserStatistic.ticket_statistics_add(self, :reduce_closed) if state_was == CLOSED_STATE
    TicketStatistics.add_statistics(self, changes['state'].join('-'))
  end

  def close_open_children
    return unless changes.has_key?(:ticket_state_id) && is_closed?
    return if close_by.is_a?(Ticket)

    open_descendants = Ticket.where(id: descendant_ids, state: [ OPEN_STATE, PROGRESSING_STATE ])
    open_descendants.each do |child|
      child.close_by = self
      child.update!(ticket_state_id: child.first_closed_state_id, updated_by_id:)
    end
  end

  def create_activity_event(status, uid = nil, title = nil)
    EventCreateService.create_activity(self, status, uid, title)
  end

  # ---------------------------------------------------------------------------
  # after_save helpers
  # ---------------------------------------------------------------------------

  def add_attachments(ids)
    id_list      = ids.split(',')
    attach_files = AttachFile.where(id: id_list, attachable_type: 'Ticket', user_id: updated_by_id)
    attach_files.update_all(attachable_id: id) if attach_files.exists?
    attach_files.each { |f| f.create_ticket_operate_log(:upload) }
  end

  def sync_description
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

  def handle_kanban_project
    return unless project_id_changed? || (kanban_column_id.present? && kanban_id.present?)

    if !project_id_changed? && kanban_column_id.present? && kanban_id.present?
      exists = KanbanColumn.where(team_id:, project_id:, kanban_id:, id: kanban_column_id).exists?
      return unless exists

      ref = KanbanColumnTicketRef.find_or_initialize_by(ticket_id: id)
      ref.update!(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
      return
    end

    children_exist = children.exists?
    Ticket.where(team_id:, id: descendant_ids).update_all(project_id:) if children_exist

    old_project = project_id_was.to_i.zero? ? nil : Project.find_by(id: project_id_was)
    new_project = project_id.zero? ? nil : project

    if old_project&.is_kanban? && new_project&.is_kanban?
      kanban_column_ticket_refs.first&.update(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
      if children_exist
        KanbanColumnTicketRef.where(ticket_id: descendant_ids).each do |ref|
          ref.update(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
        end
      end
    elsif old_project&.is_kanban? && !new_project&.is_kanban?
      ids = children_exist ? [ id ] + descendant_ids : [ id ]
      KanbanColumnTicketRef.where(ticket_id: ids).destroy_all
    elsif new_project&.is_kanban? && !old_project&.is_kanban?
      kanban_column_ticket_refs.create(kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
      if children_exist
        descendant_ids.each do |tid|
          KanbanColumnTicketRef.create(ticket_id: tid, kanban_id:, kanban_column_id:, operator_id: updated_by&.id)
        end
      end
    end
  end

  def persist_cannot_modify_attrs
    return if cannot_modify_attrs.blank?

    rec = TicketInfo.find_or_initialize_by(ticket_id: id)
    rec.cannot_modify_attrs = (rec.cannot_modify_attrs.to_s.split(',') | cannot_modify_attrs).join(',')
    rec.save
  end

  def invalidate_count_caches
    Rails.cache.delete_multi(count_cache_keys)
  end

  def count_cache_keys
    [
      "#{COUNT_HASH_KEY}#{repo_id}",
      "#{COUNT_GROUP_HASH_KEY}#{try(:repo).try(:namespace_id)}",
      "#{COUNT_GROUP_TICKETS}#{try(:repo).try(:namespace_id)}"
    ]
  end

  def resolve_category_string(category)
    if category.is_a?(Integer)
      TicketType::CATEGORY_INT_TO_STRING_MAPS[category]
    elsif category.is_a?(String)
      {
        TicketType::TASK        => TicketType::TASK,
        TicketType::BUG         => TicketType::BUG,
        TicketType::REQUIREMENT => TicketType::FEATURE,
        TicketType::FEATURE     => TicketType::FEATURE
      }[category]
    end
  end
end
