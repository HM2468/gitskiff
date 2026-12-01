# encoding: utf-8

# == Schema Information
#
# Table name: tickets(Issues)
#
#  id               :integer          not null, primary key
#  deleted_at       :datetime
#  depth            :integer          default(0), not null
#  ident_iid        :integer
#  comment_count    :integer          default(0)
#  sort             :integer          default(0), not null
#  source           :string(32)
#  created_at       :datetime
#  updated_at       :datetime
#  assignee_id      :integer          default(0)
#  author_id        :integer
#  field_set_id     :bigint(8)        not null
#  parent_id        :integer          default(0)
#  priority_id      :integer          default(0)
#  repo_id          :integer          default(0)
#  root_id          :integer          default(0), not null
#  state_id         :integer          default(1)
#  team_id          :integer          default(0), not null
#  updated_by_id    :integer
#
# Indexes
#
#  idx_tickets_assignee                           (assignee_id)
#  idx_tickets_author_updated                     (author_id,updated_at)
#  idx_tickets_created                            (created_at)
#  idx_tickets_deleted                            (deleted_at)
#  idx_tickets_field_set                          (field_set_id)
#  idx_tickets_parent                             (parent_id)
#  idx_tickets_repo_created                       (repo_id,created_at)
#  idx_tickets_repo_state_id_priority_id_created  (repo_id,state_id,priority_id,created_at)
#  idx_tickets_repo_type_ident_iid                (repo_id,field_set_id,ident_iid) UNIQUE WHERE ((repo_id > 0) AND (ident_iid IS NOT NULL))
#  idx_tickets_root_id_sort                       (root_id,sort)
#  idx_tickets_source                             (source)
#  idx_tickets_team_created                       (team_id,created_at)
#  idx_tickets_team_deleted                       (team_id,deleted_at)
#  idx_tickets_team_id_created                    (team_id,id,created_at)
#  idx_tickets_team_repo_created                  (team_id,repo_id,created_at)
#  idx_tickets_team_state_id_priority_id_created  (team_id,state_id,priority_id,created_at)
#  idx_tickets_team_state_id_repo_created         (team_id,state_id,repo_id,created_at)
#  idx_tickets_team_type_ident_iid                 (team_id,field_set_id,ident_iid) UNIQUE WHERE ((COALESCE(repo_id, 0) = 0) AND (ident_iid IS NOT NULL))
#
# Foreign Keys
#
#  fk_rails_...  (field_set_id => ticket_types.id)
#

class Ticket < ActiveRecord::Base
  # Presentation metadata populated by Tickets::ListService for link lists.
  attr_accessor :ref_type, :direction

  include TicketAttributes
  # ident_iid / ident (the per-type number and the "<key>-<number>" ident)
  # come from Ident; unlike pull requests a ticket has no per-repo iid
  include Ident

  include Gitskiff::Routes.url_helpers
  include PunditCan
  include TicketTree
  include TicketLabelSync
  include TicketCollaboratorSync
  include TicketOperateLog

  COUNT_HASH_KEY        = '@ticket_count_hash@:'
  COUNT_GROUP_HASH_KEY  = '@group_ticket_count_hash@:'
  COUNT_GROUP_TICKETS   = '@group_tickets_count@:'

  DEFAULT_SORT = 20

  MAX_CREATE_TICKET_COUNT = 20

  # Deepest a ticket can nest: depth 0 (top-level) -> 1 -> 2. A ticket at
  # depth 2 has no room for a child (would be depth 3), so it can't gain a
  # sub-ticket.
  MAX_DEPTH = 2

  SOURCE_FORM_SCHEMA_WEB = 'form-schema-web'

  attr_accessor :close_by, :label_ids, :label_names, :collaborator_ids, :link_children, :attachment_ids,
                :skip_notify, :bulk_operate,
                :updated_through_object, :copied_ticket_id,
                :reopened, :reopened_at
  attr_accessor :skip_operate_log_attrs

  # Ticket ↔ Ticket links (source_type = 'Ticket')
  has_many :ticket_links,        -> { where(source_type: 'Ticket') },
           foreign_key: :ticket_id, dependent: :delete_all
  has_many :link_tickets,        through: :ticket_links, class_name: 'Ticket', source: :target_ticket
  # PR → Ticket links (source_type = 'PullRequest', ticket_id = pull_request.id)
  has_many :pr_ticket_links,     -> { where(source_type: 'PullRequest') },
           class_name: 'TicketLink', foreign_key: :target_id, dependent: :delete_all
  has_many :linked_pull_requests, through: :pr_ticket_links, source: :pull_request
  has_many :ticket_collaborators, dependent: :delete_all
  has_many :collaborators,  through: :ticket_collaborators, source: :user
  has_many :operate_logs,   as: :target, dependent: :delete_all, inverse_of: :target
  has_many :children,       class_name: :Ticket, foreign_key: :parent_id, dependent: :destroy
  has_many :events,         as: :target, dependent: :delete_all
  has_many :label_ticket_refs,  class_name: 'LabelTicketRef', foreign_key: 'ticket_id', dependent: :delete_all
  has_many :labels,         through: :label_ticket_refs, class_name: 'Label', source: :label

  has_many :ticket_collections,  dependent: :delete_all

  has_many :wiki_entry_ticket_refs, foreign_key: :ticket_id, dependent: :delete_all

  belongs_to :ticket_type, class_name: 'TicketType', foreign_key: :field_set_id, optional: true
  alias_attribute :type_id, :field_set_id
  belongs_to :ticket_state, foreign_key: :state_id
  belongs_to :sprint, optional: true
  belongs_to :root_ticket, class_name: :Ticket, foreign_key: :root_id
  has_many :ticket_field_values, dependent: :destroy
  alias_method :field_values, :ticket_field_values

  before_destroy :check_action_other_than_the_creator, prepend: true
  # Runs before the dependent field-value cascade so title / description stay
  # readable for the ticket.deleted payload published after commit.
  before_destroy :stash_core_fields, prepend: true

  after_create :sync_core_field_values, prepend: true
  after_update :sync_core_field_values, prepend: true
  after_commit :expire_cache_for_repo

  validates :description, length: { maximum: 65535, message: :ticket_text_is_to_long }

  validate :assigned_validate,                          if: -> { skip_notify.nil? }
  validate :parent_validate
  validate :belong_repo_validate

  validate :collaborator_validate
  validate :sprint_assignment_validate
  before_create :on_ticket_before_create
  before_save   :on_ticket_before_save
  after_create  :on_ticket_after_create
  after_update  :on_ticket_after_update
  after_save    :on_ticket_after_save
  # Assigning a sprint takes over the due date (cf_deadline) while the sprint
  # has an end date — sync immediately, like every save-driven sprint change.
  after_save    :sync_sprint_deadline!, if: :saved_change_to_sprint_id?
  after_destroy :on_ticket_after_destroy
  after_commit  :on_ticket_commit

  scope :cared,               ->(user) { where('tickets.assignee_id = :user OR tickets.author_id = :user', user: user.id) }
  scope :assigned,            ->(user) { where(assignee_id: user) }
  COLLABORATING_SQL = 'tickets.assignee_id = :user OR tickets.id IN ' \
                      '(SELECT ticket_id FROM ticket_collaborators WHERE user_id = :user)'
  # Assigned to the user or listed as a collaborator
  scope :collaborating,       ->(user) { where(COLLABORATING_SQL, user: user.id) }
  # Created by the user or collaborating
  scope :involving,           ->(user) { where("tickets.author_id = :user OR #{COLLABORATING_SQL}", user: user.id) }
  scope :authored,            ->(user) { where(author_id: user) }
  scope :recent,              -> { order('tickets.created_at DESC') }
  scope :no_assigned,         -> { where(assignee_id: 0) }
  # A ticket's phase is its state's (TicketState enum, prefix phase_)
  TicketAttributes::STATE_PHASES.each do |phase|
    scope :"phase_#{phase}", -> { joins(:ticket_state).merge(TicketState.public_send(:"phase_#{phase}")) }
  end
  scope :not_finished,        -> { joins(:ticket_state).where(ticket_states: { phase: UNFINISHED_PHASES }) }
  scope :not_in_team,         -> { where(team_id: 0) }
  # Backlog membership: not scheduled into any sprint
  scope :unscheduled,         -> { where(sprint_id: nil) }
  DEADLINE_FIELD_ID = 1
  TITLE_FIELD_KEY = 'cf_title'.freeze
  DESCRIPTION_FIELD_KEY = 'cf_description'.freeze
  DEADLINE_FIELD_KEY = 'cf_deadline'.freeze
  # Both "start" fields are cleared by the sprint deadline sync when they
  # would fall after the sprint-managed due date.
  SPRINT_START_FIELD_KEYS = %w[cf_plan_started_at cf_started_at].freeze

  # Due date (a calendar day, see LocalDay) before +today+ — the viewer's
  # local date; a ticket due today is not overdue yet.
  scope :overdue_tickets, ->(today = Date.current) {
    joins(<<~SQL.squish)
      INNER JOIN ticket_fields f_deadline
        ON f_deadline.ticket_field_set_id = tickets.field_set_id
       AND f_deadline.field_key = 'cf_deadline'
      INNER JOIN ticket_field_values fv
        ON fv.ticket_id = tickets.id
       AND fv.field_id = f_deadline.id
    SQL
      .where('fv.value_dt < ?', LocalDay.day_start(today))
  }
  scope :not_internal_repo, -> {
    joins('INNER JOIN repos ON repos.id = tickets.repo_id')
      .where('tickets.team_id = ? OR repos.visibility = ?', 0, 'public')
  }

  scope :active,    -> { where(deleted_at: nil) }
  scope :deleted,   -> { where.not(deleted_at: nil) }
  scope :in_recycle_bin, -> { where.not(deleted_at: nil) }

  class << self
    def my_ticket_recycle_bid_ids(current_user)
      return [] if current_user.blank?
      deleted
        .joins('LEFT JOIN ticket_collaborators ON ticket_collaborators.ticket_id = tickets.id')
        .where('tickets.author_id = :u OR tickets.assignee_id = :u OR ticket_collaborators.user_id = :u', u: current_user.id)
        .pluck(:id)
        .uniq
    end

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

    # Search text matching: a type key or ident prefix — "ISSUE" is every
    # ISSUE ticket (a shorter prefix, "ISS", the types whose key starts with
    # it), "ISSUE-1" also ISSUE-10 … ISSUE-19, ISSUE-100 …; a bare number is
    # that number of every type ("#123") — or a title substring, OR-ed like
    # the ident prefix match it replaces. Keys are upper case in the
    # database, so the text is upper-cased; anything else is a title search.
    def fuzzy_search(keyword)
      keyword = keyword.to_s.strip.delete_prefix('#')
      ident = ident_prefix_sql(keyword)
      return joins_title.where('fv_title.value_text LIKE :title', title: "%#{keyword}%") unless ident

      joins_ident.joins_title.where("(#{ident}) OR fv_title.value_text LIKE :title", title: "%#{keyword}%")
    end

    # SQL on the joined type (joins_ident) selecting the tickets the ident
    # prefix +keyword+ names, nil when the text is not one
    def ident_prefix_sql(keyword)
      return "tickets.ident_iid = #{keyword.to_i}" if keyword.match?(Gitskiff::Regex::ONLY_DIGITS)

      match = keyword.upcase.match(Gitskiff::Regex::TICKET_IDENT_PREFIX)
      return unless match

      sql = "ident_types.ident_key LIKE #{connection.quote("#{match[:key]}%")}"
      sql += " AND CAST(tickets.ident_iid AS text) LIKE #{connection.quote("#{match[:number]}%")}" if match[:number].present?
      sql
    end

    # JOIN for the field-backed title (cf_title) so SQL-level title
    # conditions keep working after the tickets.title column was dropped.
    def joins_title
      joins(<<~SQL.squish)
        LEFT JOIN ticket_fields f_title
          ON f_title.ticket_field_set_id = tickets.field_set_id
         AND f_title.field_key = 'cf_title'
        LEFT JOIN ticket_field_values fv_title
          ON fv_title.ticket_id = tickets.id
         AND fv_title.field_id = f_title.id
      SQL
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
      joins('LEFT JOIN ticket_collaborators ON ticket_collaborators.ticket_id = tickets.id')
        .where('tickets.author_id = :u OR tickets.assignee_id = :u OR ticket_collaborators.user_id = :u', u: current_user.id)
        .pluck(:id)
        .uniq
    end
  end

  def body
    description
  end

  # ---------------------------------------------------------------------------
  # State helpers
  # ---------------------------------------------------------------------------

  # A ticket's phase is its state's, never stored on the ticket: `phase` is
  # the value (not_started / progressing / resolved / rejected, nil without a
  # state), so every state change — show page, API, a board drop — carries
  # the phase along. The reverse move, by phase, goes through
  # TicketStateSet#entry_state (the phase's default state).
  delegate :phase, to: :ticket_state, allow_nil: true

  # Phase predicates of the state enum: phase_not_started?, phase_progressing?,
  # phase_resolved?, phase_rejected? (nil without a state)
  delegate(*TicketAttributes::STATE_PHASES.map { |phase| :"phase_#{phase}?" }, to: :ticket_state, allow_nil: true)

  def not_finished?
    UNFINISHED_PHASES.include?(ticket_state&.phase)
  end

  def expired?
    dt = field_value_for('cf_deadline')&.value_dt
    dt.present? && dt < Time.current
  end

  # Returns a compact string describing the current ticket state for activity events.
  def state_display_message
    title = ticket_state.display_title
    "system:#{ticket_state.is_system?}|#{ticket_state.icon}|#{ticket_state.color}|#{title}"
  end

  # ---------------------------------------------------------------------------
  # Ticket type helpers
  # ---------------------------------------------------------------------------

  def source_form_schema_web?
    source == SOURCE_FORM_SCHEMA_WEB
  end

  def ticket_type_id
    field_set_id
  end

  def ticket_field_set_type
    ticket_type&.ticket_type
  end

  def has_ticket_type?(ticket_type_id)
    return false if ticket_type_id.blank?
    team_ticket_type_scope.exists?(id: ticket_type_id)
  end

  def first_not_started_state_id = ticket_type&.first_not_started_state_id
  def first_resolved_state_id    = ticket_type&.entry_state('resolved')&.id
  def resolved_state_ids         = ticket_type&.resolved_state_ids || []
  def rejected_state_ids         = ticket_type&.rejected_state_ids || []
  def progressing_state_ids      = ticket_type&.progressing_state_ids || []

  def in_repo?
    repo_id.present? && repo_id != 0
  end

  def saved?
    id && persisted?
  end

  def in_recycle_bin?
    deleted_at.present?
  end

  def ticket_created_at
    created_at
  end

  def soft_delete!(deleted_by_id)
    update_columns(deleted_at: Time.current, updated_by_id: deleted_by_id)
  end

  def recover!
    update_column(:deleted_at, nil)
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

      active_user_ids = team.team_users.map(&:id).to_set

      users     = []
      assigneer = assignee
      if assignee_id_changed?
        old_assignee = User.find_by_id(assignee_id_was)
        assigneer = old_assignee if old_assignee.present? && active_user_ids.include?(old_assignee.id)
      end

      ([ assigneer, author ] + collaborators).each do |user|
        next if user.blank? || users.include?(user)
        users << user if active_user_ids.include?(user.id)
      end

      author_ids    = comments.pluck(:author_id).uniq
      comment_users = User.where(id: author_ids).select do |user|
        next if users.include?(user)
        active_user_ids.include?(user.id)
      end

      result = users + comment_users
      result.blank? ? User.none : result
    end
  end

  def public_assignable_users
    author_ids = comments.pluck(:author_id).uniq
    User.where(id: author_ids + [ author_id ])
  end

  def can_assignee_users
    return (assignable_users + repo.can_assignee_users).uniq if repo_id.to_i > 0

    (assignable_users + (team.present? ? team.users : [])).uniq
  end

  def participant_ids
    ids = [ author_id ]
    ids += ticket_collaborators.pluck(:user_id)
    ids.push(assignee_id) if assignee_id.present?
    ids
  end

  # ---------------------------------------------------------------------------
  # ---------------------------------------------------------------------------
  # PR / commit relations
  # ---------------------------------------------------------------------------

  def two_way_link_to_ticket(target_ticket, user, _ref_type = nil, _direction = nil)
    return if target_ticket.blank?
    actor_id = user&.id
    link = TicketLink.find_or_initialize_by(
      ticket_id:   id,
      target_id:   target_ticket.id,
      source_type: 'Ticket'
    )
    link.author_id      = actor_id
    link.updated_by_id  = actor_id
    link.ref_type       = TicketLink::NORMAL
    link.save!
    link
  end

  def close_by_pull_request(pullrequest)
    Ticket.transaction(requires_new: true) do
      self.updated_by = pullrequest.author
      self.close_by   = pullrequest
      update!(state_id: first_resolved_state_id, updated_by_id: pullrequest.author_id)
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  end

  # ---------------------------------------------------------------------------
  # Presentation helpers
  # ---------------------------------------------------------------------------

  def linked_title
  end

  def truncated_title(max_length)
    max_length = max_length.to_i
    return title if max_length.zero?
    title.length > max_length + 2 ? "#{title.slice(0..max_length)}..." : title
  end

  def branch_name
    val = field_value_for('cf_branch')&.value_text
    val.present? ? val.split('/', 3)[2] : nil
  end

  def delete_attributes
    html_url = if in_repo?
                 repo ? repo_ticket_url(repo, self) : ''
               else
               end
    attributes.merge(
      'html_url'        => html_url,
      'label_ids'       => labels.map(&:id),
      'collaborator_ids' => collaborator_ids,
      'comments'        => comment_count,
      'bulk_operate'    => bulk_operate
    )
  end

  # ---------------------------------------------------------------------------
  # Ticket type / state checks
  # ---------------------------------------------------------------------------

  def has_ticket_state?(state_id)
    return false if state_id.blank?
    ticket_type&.ticket_states&.exists?(id: state_id)
  end

  def has_system_field?(field_key)
    ticket_type&.fields&.exists?(field_key:, is_system: true)
  end

  def biz_attribute_keys
    keys = self.class.column_names + %w[type_id ticket_type_id ticket_field_set_type]
    keys + (ticket_type&.fields&.pluck(:field_key) || [])
  end

  def field_value_for(field_key)
    field_id = field_id_for(field_key)
    return if field_id.blank?

    if ticket_field_values.loaded?
      ticket_field_values.find { |fv| fv.field_id == field_id }
    else
      ticket_field_values.find_by(field_id:)
    end
  end

  # title / description are stored as system field values (cf_title /
  # cf_description). The columns are gone; these accessors keep every
  # `ticket.title` / `ticket.description` call site working unchanged.
  #
  # reload must also drop the field-value cache, otherwise the readers keep
  # serving the stale association target.
  def reload(*)
    super.tap do
      @field_ids_by_key = nil
      remove_instance_variable(:@title) if instance_variable_defined?(:@title)
      remove_instance_variable(:@description) if instance_variable_defined?(:@description)
      ticket_field_values.reset
    end
  end

  def title
    return @title if instance_variable_defined?(:@title)

    field_value_for(TITLE_FIELD_KEY)&.value_text
  end

  def description
    return @description if instance_variable_defined?(:@description)

    field_value_for(DESCRIPTION_FIELD_KEY)&.value_text
  end

  def title=(value)
    value = value.is_a?(String) ? value.first(191) : value
    # Persisted records write through immediately: title is not a column, so
    # assigning it alone would not make the record dirty and update callbacks
    # would never run. New records stash the value for after_create sync.
    persisted? && !new_record? ? write_core_field_value(TITLE_FIELD_KEY, value) : @title = value
  end

  def description=(value)
    value = value.is_a?(String) ? value.first(65535) : value
    persisted? && !new_record? ? write_core_field_value(DESCRIPTION_FIELD_KEY, value) : @description = value
  end

  def field_id_for(field_key)
    @field_ids_by_key ||= {}
    @field_ids_by_key[field_key] ||= begin
      fields = ticket_type&.fields
      # Preloaded lists (includes ticket_type: :ticket_fields) resolve in memory
      fields&.loaded? ? fields.find { |f| f.field_key == field_key }&.id : fields&.find_by(field_key:)&.id
    end
  end

  # Persists stashed title/description into their field-value rows. Runs
  # before the create/update event callbacks so they can read the values.
  # The stashed ivars are removed afterwards so readers fall back to the
  # persisted field values.
  def sync_core_field_values
    write_core_field_value(TITLE_FIELD_KEY, @title) if instance_variable_defined?(:@title)
    write_core_field_value(DESCRIPTION_FIELD_KEY, @description) if instance_variable_defined?(:@description)
    remove_instance_variable(:@title) if instance_variable_defined?(:@title)
    remove_instance_variable(:@description) if instance_variable_defined?(:@description)
    @field_ids_by_key = nil
  end

  def write_core_field_value(field_key, value)
    field_id = field_id_for(field_key)
    return if field_id.blank?

    fv = ticket_field_values.find_or_initialize_by(field_id:)
    return if fv.persisted? && fv.value_text == value

    fv.value_text = value
    fv.save!
  end

  # True while the ticket's sprint owns its due date: a sprint is assigned and
  # that sprint has a scheduled end. Goes through the association, so a stale
  # sprint_id (0 after a repo transfer) counts as unmanaged.
  def sprint_managed_deadline?
    sprint.present? && sprint.end_date.present?
  end

  # Syncs cf_deadline to the sprint end date (end of day) and clears start
  # dates that would fall after it. No-op unless the deadline is
  # sprint-managed. Runs from the after_save callback on sprint assignment and
  # from Sprint#sync_ticket_deadlines! on end-date changes.
  def sync_sprint_deadline!
    return unless sprint_managed_deadline?

    write_datetime_field_value(DEADLINE_FIELD_KEY, LocalDay.day_range(sprint.end_date).end)
    clear_stale_sprint_starts
  end

  # write_core_field_value's value_dt twin: one row per (ticket, field),
  # writing the column that matches the field's datetime storage.
  def write_datetime_field_value(field_key, value)
    field_id = field_id_for(field_key)
    return if field_id.blank?

    fv = ticket_field_values.find_or_initialize_by(field_id:)
    return if fv.persisted? && fv.value_dt == value

    fv.value_dt = value
    fv.save!
  end

  def clear_stale_sprint_starts
    deadline = field_value_for(DEADLINE_FIELD_KEY)&.value_dt
    return if deadline.blank?

    SPRINT_START_FIELD_KEYS.each do |key|
      value = field_value_for(key)&.value_dt
      write_datetime_field_value(key, nil) if value.present? && value > deadline
    end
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
      ex_at = (Date.current.to_time + day_num).to_i - Time.current.to_i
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
    if repo.present?
      assignee = User.find_by(id: assignee_id)
      errors.add(:assignee_id, :not_in_repo) unless (assignee && assignee.can_read_repo?(repo)) || in_visitors
    elsif team.present?
      errors.add(:assignee_id, :not_in_team) unless team.team_members.exists?(user_id: assignee_id) || in_visitors
    end
  end

  # A repo ticket must reference a repo that belongs to its team (when scoped).
  def belong_repo_validate
    self.repo_id ||= 0
    return unless repo_id_changed?

    if team_scoped? && repo_id != 0 && team.repos.find_by_id(repo_id).blank?
      errors.add(:repo_id, :not_in_team)
    end
  end

  def parent_validate
    self.parent_id ||= 0
    return unless parent_id_changed?

    errors.add(:parent_id, :self_is_parent) if parent_id == id
    # Repo issues are flat: never nested, never a parent
    return self.parent_id = 0 if in_repo? || parent&.in_repo? || !team_scoped?

    self.parent_id = 0 unless parent.present? && updated_by.can?(:read_ticket, parent)
    errors.add(:parent_id, :is_descendant_relation) if descendant_ids.include?(parent_id)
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

  # A sprint assignment must target a non-completed sprint of the ticket's own
  # team; team-less (personal-repo) tickets never join sprints. Fires only on
  # sprint_id CHANGE so completed sprints keep holding their closed tickets.
  def sprint_assignment_validate
    return unless will_save_change_to_sprint_id?
    return if sprint_id.blank?

    if team_id.to_i.zero?
      errors.add(:sprint_id, :not_available)
    elsif sprint.nil? || sprint.team_id != team_id
      errors.add(:sprint_id, :not_in_team)
    elsif sprint.status == 'completed'
      errors.add(:sprint_id, :completed)
    end
  end

  private

  def team_ticket_type_scope
    if team.present?
      TicketType.for_team(team)
    else
      TicketType.where(team_id: nil)
    end
  end

  def check_action_other_than_the_creator
    if contain_action_other_than_the_creator?
      errors.add(:base, 'This ticket has other participants and cannot be deleted. Contact the repo owner or admin if deletion is required.')
      false
    end
  end

  def contain_action_other_than_the_creator?
    current_user = Gitskiff::SafeRequestStore.store[:current_user]
    if repo.present? && !(current_user && can?(current_user, :manage, repo))
      return Rails.cache.fetch(CacheKey.ticket_collaborators(id), expires_in: 1.day) do
        comments.where.not(author_id:).exists? || operate_logs.where.not(user_id: author_id).exists?
      end
    end

    ticket_collaborators.exists? ||
      comments.where.not(author_id:).exists? ||
      (assignee_id.present? && assignee_id != 0 && assignee_id != author_id)
  end

  # ---------------------------------------------------------------------------
  # Repo integration (merged from the removed RepoIssue model)
  # ---------------------------------------------------------------------------

  class << self
    # Locates a repo ticket by ident ("ISSUE-12"), ident_iid or id within one
    # repo. A purely numeric identifier is unambiguously a number lookup
    # (GitHub's "#12" habit), falling back to the ticket id for legacy links.
    def find_by_ident_or_iid_or_id(repo_id, identifier)
      identifier = identifier.to_s.strip.delete_prefix('#')
      if identifier.match?(Gitskiff::Regex::ONLY_DIGITS)
        where(repo_id: repo_id.to_i).find_by(ident_iid: identifier.to_i) ||
          find_by(repo_id: repo_id.to_i, id: identifier.to_i)
      else
        where(repo_id: repo_id.to_i).find_by_ident(identifier)
      end
    rescue RangeError => ex
      Gitskiff::AppLogger.error("#{name}##{__method__}; #{ex.class}: #{ex.message}")
      nil
    end
  end

  # Commit-message commands (Git::ProcessCommitMessagesJob); public, the
  # private section above ends here
  public

  def close_by_commit(current_user, commit_id, message, repo_id)
    return comment_by_commit(current_user, commit_id, message, repo_id) if phase_resolved?

    self.updated_by = current_user
    update(state_id: first_resolved_state_id, updated_by_id: current_user.id)
  end

  def comment_by_commit(current_user, commit_id, message, repo_id)
    Comment.create_commit_reference_comment(self, current_user, commit_id, message, repo_id)
  end

  def link_to_commit(current_user, commit_id, repo_id)
    operate_logs.find_or_create_by(
      user_id: current_user.id,
      state_type: TicketOperateLog::STATE_TYPE[:link_commit],
      change_type: 'Commit',
      after_change_value: "#{repo_id}-#{commit_id}"
    )
  end

  private

  def expire_cache_for_repo
    repo.expire_count_cache(RepoCounterCache::OPENED_ISSUES_KEY) if repo.present?
  end


  # ---------------------------------------------------------------------------
  # Callbacks — before_create
  # ---------------------------------------------------------------------------

  def on_ticket_before_create
    init_root_sort_depth
    auto_schedule_from_parent
  end

  def init_root_sort_depth
    self.root_id = parent.present? ? (parent.root_id.zero? ? parent.id : parent.root_id) : 0
    self.depth   = parent_id.zero? ? 0 : parent.depth + 1
    self.sort    = calculate_sort
  end

  def auto_schedule_from_parent
    # deadline/plan_started_at are now stored in field_values; scheduling handled at service layer
  end

  # ---------------------------------------------------------------------------
  # Callbacks — before_save
  # ---------------------------------------------------------------------------

  def on_ticket_before_save
    # title/description truncation happens in the = writers (field-backed attrs)

    self.priority_id ||= 0

    handle_parent_id_change if parent_id_changed?
  end

  def calculate_sort
    return 0 if parent_id.zero?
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

    create_activity_event(Event::CREATED, nil, state_display_message)
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_update
  # ---------------------------------------------------------------------------

  def on_ticket_after_update
    keys = count_cache_keys + [ "@ticket_assignee@:#{id}", "@ticket_milestone@:#{id}" ]
    Rails.cache.delete_multi(keys)

    comments.update_all(repo_id:) if saved_change_to_repo_id?

    handle_state_change if saved_change_to_state_id?

    if link_children.present?
      # link_children handling delegated to subclasses if needed
    end

    if saved_change_to_assignee_id? && assignee_id.to_i > 0 && assignee_id_before_last_save.to_i > 0 &&
       assignee_id_before_last_save == updated_by_id
      add_collaborator(assignee_id_before_last_save)
    end

    create_activity_event(Event::CHANGED_STATE, nil, state_display_message) if saved_change_to_state_id?
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_save
  # ---------------------------------------------------------------------------

  # The change logs are written by TicketOperateLog#write_operate_logs
  def on_ticket_after_save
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

    add_attachments(attachment_ids) if previously_new_record? && attachment_ids.present?

    if label_ids.is_a?(Array)
      sync_label_ids
    elsif label_names.is_a?(Array)
      sync_label_names
    end

    sync_collaborator_ids if collaborator_ids.is_a?(Array)

    persist_cannot_modify_attrs
  end

  # ---------------------------------------------------------------------------
  # Callbacks — after_destroy
  # ---------------------------------------------------------------------------

  def stash_core_fields
    @title       = title
    @description = description
  end

  def on_ticket_after_destroy
    keys = count_cache_keys + [ "@ticket_assignee@:#{id}", "@ticket_milestone@:#{id}" ]
    Rails.cache.delete_multi(keys)

    NotifyDelivery.joins(:notify_event).where(notify_events: { subject_type: 'Ticket', subject_id: id }).delete_all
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
      EventBus.publish('ticket.created', actor: updated_by, subject: self, team:) unless skip_notify

    elsif transaction_include_any_action?([ :update ])
      return if skip_notify
      if previous_changes.has_key?('state_id')
        EventBus.publish('ticket.state_changed', actor: updated_by, subject: self, team:,
                         metadata: event_changes('state', TicketState, :display_title)) unless bulk_operate
      end

      if previous_changes.has_key?('field_set_id')
        EventBus.publish('ticket.type_changed', actor: updated_by, subject: self, team:,
                         metadata: event_changes('field_set', TicketType, :display_name, as: 'type')) unless bulk_operate
      end

      if previous_changes.has_key?('assignee_id')
        prev_id, curr_id = previous_changes[:assignee_id]
        unless bulk_operate
          metadata = event_changes('assignee', User, :name)
          if curr_id.to_i.zero?
            EventBus.publish('ticket.unassigned', actor: updated_by, subject: self, team:, metadata:)
          else
            EventBus.publish('ticket.assigned', actor: updated_by, subject: self, team:, metadata:)
          end
        end
      end

    else
      EventBus.publish('ticket.deleted', actor: updated_by, subject: self, team:) unless skip_notify
    end
  end

  # metadata['changes'] for the webhook payload: { as => { from: {id, name}, to: {id, name} } }
  def event_changes(attr, klass, name_method, as: attr)
    ids     = previous_changes["#{attr}_id"].map { |v| v.to_i.zero? ? nil : v }
    records = klass.where(id: ids.compact).index_by(&:id)
    from, to = ids.map { |id| id && { 'id' => id, 'name' => records[id]&.public_send(name_method) } }
    { 'changes' => { as => { 'from' => from, 'to' => to } } }
  end

  # ---------------------------------------------------------------------------
  # State change side-effects
  # ---------------------------------------------------------------------------

  # Runs from after_update on every state change, whichever path wrote it
  # (board drop, show page, API, auto-close): resolving a ticket also
  # resolves its unfinished descendants, on the resolved default state
  def handle_state_change
    close_open_children if phase_resolved?
  end

  def close_open_children
    return if close_by.is_a?(Ticket)

    open_descendants = Ticket.joins(:ticket_state)
                             .where(id: descendant_ids)
                             .where(ticket_states: { phase: UNFINISHED_PHASES })
    return if open_descendants.empty?

    field_set_ids = open_descendants.map(&:field_set_id).uniq
    field_set_map = TicketType.where(id: field_set_ids)
                                  .includes(ticket_state_set: :ticket_states)
                                  .index_by(&:id)

    open_descendants.group_by(&:field_set_id).each do |fset_id, desc_tickets|
      resolved_state_id = field_set_map[fset_id]&.entry_state('resolved')&.id
      next if resolved_state_id.nil?

      Ticket.where(id: desc_tickets.map(&:id)).update_all(
        state_id: resolved_state_id,
        updated_by_id:
      )
    end
  end

  def create_activity_event(status, uid = nil, title = nil)
    Events::Factory.create_activity(self, status, uid, title)
  end

  # ---------------------------------------------------------------------------
  # after_save helpers
  # ---------------------------------------------------------------------------

  def add_attachments(ids)
    id_list      = ids.split(',')
    attach_files = AttachFile.where(id: id_list, attachable_type: 'Ticket', user_id: updated_by_id)
    attach_files.update_all(attachable_id: id) if attach_files.exists?
    attach_files.each { |f| f.create_attachable_operate_log(:upload) }
  end

  def persist_cannot_modify_attrs
    # cannot_modify_attrs column removed; no-op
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
end
