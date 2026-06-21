module TicketAttributes
  extend ActiveSupport::Concern

  # ── Priority level semantics (maps to tickets.priority integer) ──────────
  PRIORITY_NONE     = 0
  PRIORITY_LOW      = 1
  PRIORITY_MEDIUM   = 2
  PRIORITY_HIGH     = 3
  PRIORITY_CRITICAL = 4
  PRIORITY_LEVELS   = (0..4).to_a.freeze

  # ── Priority presets ─────────────────────────────────────────────────────
  PRIORITY_CUSTOM   = 0
  PRIORITY_SEVERITY = 1
  PRIORITY_P_LEVEL  = 2
  PRIORITY_URGENCY  = 3
  PRIORITY_PRESETS  = [ PRIORITY_SEVERITY, PRIORITY_P_LEVEL, PRIORITY_URGENCY ].freeze

  # ── State presets ────────────────────────────────────────────────────────
  STATE_CUSTOM  = 0
  STATE_KANBAN  = 1
  STATE_SCRUM   = 2
  STATE_LINEAR  = 3
  STATE_PRESETS = [ STATE_KANBAN, STATE_SCRUM, STATE_LINEAR ].freeze

  # ── Valid values for ticket_states.category ──────────────────────────────
  STATE_CATEGORIES = %w[open progressing closed rejected].freeze

  # ── Top-level pin values ─────────────────────────────────────────────────
  TOP_LEVEL_HIGH   = 3
  TOP_LEVEL_MEDIUM = 2
  TOP_LEVEL_LOW    = 1
  TOP_LEVEL_NONE   = 0
  ALL_TOP_LEVELS   = [ TOP_LEVEL_HIGH, TOP_LEVEL_MEDIUM, TOP_LEVEL_LOW, TOP_LEVEL_NONE ].freeze

  # ── Ticket type discriminator ────────────────────────────────────────────
  TYPE_IS_TICKET = 0
  TYPE_IS_TASK   = 1

  included do
    belongs_to :repo
    belongs_to :author, class_name: 'User'
    belongs_to :assignee, class_name: 'User'
    belongs_to :updated_by, class_name: 'User'
    belongs_to :team, optional: true
    include NullableTeam
    belongs_to :parent, foreign_key: 'parent_id', class_name: 'Ticket'
    has_many :notes, as: :noteable, dependent: :destroy
    has_many :attach_files, as: :attachable

    validates :author, presence: true
    validates :title, presence: { message: 'Title cannot be empty' }, length: { maximum: 191 }

    scope :opened, -> { with_state(:opened) }
    scope :closed, -> { with_state(:closed) }
    scope :started, -> { with_state(:started) }
    scope :approved, -> { with_state(:approved) }
    scope :of_user_team, ->(team) { where(repo_id: team.repo_ids, assignee_id: team.member_ids) }
    scope :assigned, ->(u) { where(assignee_id: u.id) }
    scope :recent, -> { order('created_at DESC') }
    scope :public_only, -> { joins(:repo).where(repos: { public: true }) }

    delegate :name, :email, to: :author, prefix: true
    delegate :name, :email, to: :assignee, allow_nil: true, prefix: true
  end

  module ClassMethods
    def search(query)
      where("#{self.table_name}.title like :query", query: "%#{query}%")
    end
  end

  def display_title
    title
  end

  def today?
    Date.today == created_at.to_date
  end

  def new?
    today? && created_at == updated_at
  end

  def is_being_reassigned?
    assignee_id_changed?
  end

  def priority_label(locale = I18n.locale)
    team&.priority_label(priority_id.to_i, locale)
  end

  def priority_config
    team&.effective_priorities&.find { |p| p.level == priority_id.to_i }
  end

  def state_category
    ticket_state&.category
  end

  def participates
    participates = [ author ]
    note_users = if self.is_a?(PullRequest)
                   self.notes.map(&:author_id) rescue []
                 else
                   Note.where(noteable_type: self.class.name, noteable_id: self.id, repo_id: self.repo_id)
                       .order('id ASC').uniq.pluck(:author_id)
                 end
    note_users.delete(author.id)
    participates.concat User.where(id: note_users) unless note_users.empty?
    participates
  end
end
