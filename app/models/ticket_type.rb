# == Schema Information
#
# Table name: ticket_types
#
#  id                     :bigint(8)        not null, primary key
#  color                  :string(16)       default("#8C92A4"), not null
#  icon                   :string(64)
#  ident_key              :string(5)
#  ident_prefix           :string(1)
#  is_system              :boolean          default(FALSE), not null
#  name                   :string(64)
#  name_i18n_key          :string(128)
#  serial                 :integer
#  type_name              :string(64)       not null
#  visible                :boolean          default(TRUE), not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  team_id                :integer
#  ticket_priority_set_id :bigint(8)        not null
#  ticket_state_set_id    :bigint(8)        not null
#
# Indexes
#
#  idx_field_sets_priority_set           (ticket_priority_set_id)
#  idx_field_sets_state_set              (ticket_state_set_id)
#  idx_field_sets_system_key             (name_i18n_key) UNIQUE WHERE (team_id IS NULL)
#  idx_field_sets_system_ticket_type     (type_name) UNIQUE WHERE (team_id IS NULL)
#  idx_field_sets_team_id                (team_id)
#  idx_field_sets_team_name              (team_id,name) UNIQUE WHERE (team_id IS NOT NULL)
#  idx_field_sets_team_ticket_type       (team_id,type_name) UNIQUE WHERE (team_id IS NOT NULL)
#  idx_ticket_types_system_ident_key     (ident_key) UNIQUE WHERE ((team_id IS NULL) AND (ident_key IS NOT NULL))
#  idx_ticket_types_system_ident_prefix  (ident_prefix) UNIQUE WHERE ((team_id IS NULL) AND (ident_prefix IS NOT NULL))
#  idx_ticket_types_team_ident_key       (team_id,ident_key) UNIQUE WHERE ((team_id IS NOT NULL) AND (ident_key IS NOT NULL))
#  idx_ticket_types_team_ident_prefix    (team_id,ident_prefix) UNIQUE WHERE ((team_id IS NOT NULL) AND (ident_prefix IS NOT NULL))
#
# Foreign Keys
#
#  fk_rails_...  (ticket_priority_set_id => ticket_priority_sets.id)
#  fk_rails_...  (ticket_state_set_id => ticket_state_sets.id)
#
class TicketType < ActiveRecord::Base
  TICKET_TYPE_ISSUE       = 'issue'.freeze
  TICKET_TYPE_BUG         = 'bug'.freeze
  TICKET_TYPE_FEATURE     = 'feature'.freeze
  TICKET_TYPE_REQUIREMENT = 'requirement'.freeze
  TICKET_TYPE_VULNERABILITY = 'vulnerability'.freeze
  TICKET_TYPE_CHORE       = 'chore'.freeze
  # Global type behind personal-repo issues only (team repos use the team's
  # `issue` type); never offered to, copied to or edited by teams.
  TICKET_TYPE_REPO_ISSUE  = 'repo_issue'.freeze

  # Short aliases kept for existing callers (e.g. tree search filters)
  ISSUE       = TICKET_TYPE_ISSUE
  BUG         = TICKET_TYPE_BUG
  FEATURE     = TICKET_TYPE_FEATURE
  REQUIREMENT = TICKET_TYPE_REQUIREMENT

  TICKET_TYPE_MAPS = {
    TICKET_TYPE_ISSUE => TICKET_TYPE_ISSUE,
    TICKET_TYPE_BUG => TICKET_TYPE_BUG,
    TICKET_TYPE_FEATURE => TICKET_TYPE_FEATURE,
    TICKET_TYPE_REQUIREMENT => TICKET_TYPE_FEATURE
  }.freeze

  # Legacy integer codes kept for old exports / statistics compatibility
  REQUIREMENT_INT = 1
  BUG_INT         = 2
  ISSUE_INT       = 3

  TICKET_TYPE_INT_TO_STRING_MAPS = {
    REQUIREMENT_INT => TICKET_TYPE_FEATURE,
    BUG_INT => TICKET_TYPE_BUG,
    ISSUE_INT => TICKET_TYPE_ISSUE
  }.freeze

  # Jira-style key of a type's tickets ("<ident_key>-<ident_iid>", ISSUE-123).
  # The shape is Gitskiff::Regex::TICKET_IDENT_KEY_PATTERN: a letter first,
  # then uppercase letters / digits, two to five characters.
  IDENT_KEY_MIN_LENGTH = 2
  IDENT_KEY_MAX_LENGTH = 5
  IDENT_KEY_PATTERN = Gitskiff::Regex::TICKET_IDENT_KEY_PATTERN

  belongs_to :team, optional: true
  belongs_to :ticket_state_set
  belongs_to :ticket_priority_set
  has_many :ticket_states, through: :ticket_state_set
  has_many :ticket_priorities, through: :ticket_priority_set
  has_many :ticket_fields, foreign_key: :ticket_field_set_id, dependent: :destroy
  alias_method :fields, :ticket_fields
  has_many :tickets, foreign_key: :field_set_id

  validates :color, presence: true
  validates :type_name, presence: true,
                        uniqueness: { scope: :team_id, conditions: -> { where.not(team_id: nil) } },
                        if: -> { team_id.present? }
  validates :type_name, uniqueness: { conditions: -> { where(team_id: nil) } },
                        if: -> { team_id.blank? }
  validate  :name_xor_i18n_key

  validates :ident_key, presence: true, format: { with: IDENT_KEY_PATTERN }
  validate  :ident_key_unique_in_scope
  before_validation :normalize_ident_key
  before_validation :assign_ident_key

  validates :ident_prefix, presence: true, format: { with: /\A[A-Z]\z/ }
  validates :ident_prefix, uniqueness: { scope: :team_id, conditions: -> { where.not(team_id: nil) } },
                           if: -> { team_id.present? }
  validates :ident_prefix, uniqueness: { conditions: -> { where(team_id: nil) } },
                           if: -> { team_id.blank? }

  before_validation :assign_ident_prefix

  before_destroy :remove_core_system_fields, prepend: true
  before_destroy :guard_system

  # Team-owned types (system copies + custom), plus the global system
  # templates as a fallback for teams that do not own copies yet. The
  # personal-repo issue type is never part of it.
  scope :for_team, ->(team) {
    where(team_id: team.id)
      .or(
        where(is_system: true, visible: true, team_id: nil).where.not(
          type_name: where(team_id: team.id, is_system: true).select(:type_name)
        )
      )
      .where.not(type_name: TICKET_TYPE_REPO_ISSUE)
      .order(:serial)
  }

  # The single type every personal-repo issue uses (seeded, invisible)
  scope :personal_repo_issue, -> { where(team_id: nil, type_name: TICKET_TYPE_REPO_ISSUE) }

  def display_name(locale = I18n.locale)
    return name if name.present?
    I18n.t(name_i18n_key, locale:) if name_i18n_key.present?
  end
  alias_method :title, :display_name
  alias_method :i18n_title, :display_name

  def first_not_started_state_id
    entry_state('not_started')&.id
  end

  def entry_state(phase) = ticket_state_set&.entry_state(phase)

  def resolved_state_ids
    ticket_states.phase_resolved.pluck(:id)
  end

  def rejected_state_ids
    ticket_states.phase_rejected.pluck(:id)
  end

  def progressing_state_ids
    ticket_states.phase_progressing.pluck(:id)
  end

  def issue?
    type_name == TICKET_TYPE_ISSUE
  end

  # Global template id of the "issue" system type
  def self.issue_id
    find_by(type_name: TICKET_TYPE_ISSUE, team_id: nil)&.id
  end

  private

  def normalize_ident_key
    self.ident_key = ident_key.to_s.upcase.strip
  end

  # Falls back to a key derived from the name (then type_name, for the
  # i18n-named system types) when the caller left it blank. Only a starting
  # point — the type form lets the user edit it, and a taken default fails
  # the uniqueness check rather than being suffixed silently.
  def assign_ident_key
    return if ident_key.present?

    self.ident_key = [ name, type_name ].filter_map { |source| self.class.default_ident_key(source) }.first
  end

  # Letters of the source only — a number in the name never lands in the
  # key — cut to the key length: "Bug" => BUG, "Epic 2" => EPIC, "2024
  # roadmap" => ROADM. Nil when fewer than IDENT_KEY_MIN_LENGTH letters are
  # left ("A1"), so the next source is tried and the form asks instead.
  def self.default_ident_key(source)
    cleaned = source.to_s.upcase.gsub(/[^A-Z]/, '')
    return if cleaned.length < IDENT_KEY_MIN_LENGTH

    cleaned[0, IDENT_KEY_MAX_LENGTH]
  end

  # Unique among the types one team can use — its own rows plus the global
  # system templates it falls back to — and among the global system
  # templates themselves. The two partial unique indexes are the narrower
  # DB-level guard; this also covers a custom type taking a global key.
  # A system copy replaces the global template of its type in the team's
  # scope, so the copy may take that template's key.
  def ident_key_unique_in_scope
    return if ident_key.blank?

    scope = if team
              relation = self.class.for_team(team)
              relation = relation.where.not(type_name:) if is_system
              relation
            else
              self.class.where(team_id:)
            end
    return unless scope.where.not(id:).exists?(ident_key:)

    errors.add(:ident_key, :taken)
  end

  # Auto-assigns the next free A-Z letter within this type's team scope
  # (team_id nil is its own scope, same as the name/type_name indexes)
  # when the caller hasn't explicitly set one. Explicit values are left
  # alone so seeds / imports can pin a specific letter (e.g. "issue" => I).
  def assign_ident_prefix
    return if ident_prefix.present?

    taken = self.class.where(team_id:).where.not(id:).pluck(:ident_prefix).compact.to_set
    self.ident_prefix = ('A'..'Z').find { |letter| !taken.include?(letter) }
  end

  # cf_title / cf_description are system fields stamped onto EVERY type
  # (custom ones included) by the field-backed title migration. They must not
  # be deletable individually, but deleting the whole type takes them along —
  # remove them directly (values first) so TicketField's system-field guard
  # does not abort the cascade.
  def remove_core_system_fields
    ids = TicketField.where(ticket_field_set_id: id, field_key: [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ]).pluck(:id)
    return if ids.empty?

    TicketFieldValue.where(field_id: ids).delete_all
    TicketField.where(id: ids).delete_all
  end

  def name_xor_i18n_key
    errors.add(:base, 'name or name_i18n_key must be present') if name.blank? && name_i18n_key.blank?
  end

  # System types are editable but must never be deleted
  def guard_system
    throw(:abort) if is_system?
  end
end
