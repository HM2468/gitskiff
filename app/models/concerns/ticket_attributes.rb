module TicketAttributes
  extend ActiveSupport::Concern

  STATE_KANBAN  = 1
  STATE_SCRUM   = 2
  STATE_LINEAR  = 3
  STATE_PRESETS = [ STATE_KANBAN, STATE_SCRUM, STATE_LINEAR ].freeze

  # Valid values for ticket_states.phase. A phase has one name everywhere:
  # value, i18n key (ticket_phases.*) and English label
  STATE_PHASES      = %w[not_started progressing resolved rejected].freeze
  UNFINISHED_PHASES = %w[not_started progressing].freeze
  FINISHED_PHASES   = %w[resolved rejected].freeze

  included do
    belongs_to :repo
    belongs_to :author, class_name: 'User'
    belongs_to :assignee, class_name: 'User'
    belongs_to :updated_by, class_name: 'User'
    belongs_to :team, optional: true
    include NullableTeam
    belongs_to :parent, foreign_key: 'parent_id', class_name: 'Ticket'
    has_many :comments, as: :target, dependent: :destroy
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
    Date.current == created_at.to_date
  end

  def new?
    today? && created_at == updated_at
  end

  def priority_label(locale = I18n.locale)
    team&.priority_label(priority_id.to_i, locale)
  end

  def participates
    participates = [ author ]
    comment_users = Comment.where(target_type: self.class.name, target_id: self.id, repo_id: self.repo_id)
                           .order('id ASC').uniq.pluck(:author_id)
    comment_users.delete(author.id)
    participates.concat User.where(id: comment_users) unless comment_users.empty?
    participates
  end
end
