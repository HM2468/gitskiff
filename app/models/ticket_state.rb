# encoding: utf-8

# == Schema Information
#
# Table name: ticket_states(Ticket states)
#
#  id         :integer          not null, primary key
#  color      :string(191)
#  command    :string(191)
#  icon       :string(191)
#  serial     :integer
#  title      :string(191)
#  created_at :datetime
#  updated_at :datetime
#  team_id    :integer
#
# Indexes
#
#  index_ticket_states_on_team_id            (team_id)
#  index_ticket_states_on_title_and_team_id  (title,team_id) UNIQUE
#

class TicketState < ActiveRecord::Base
  include Serial

  SYSTEM_STATE = 0

  SYSTEM_TITLE_KEYS = %w[
    backlog doing done accepted canceled
    declined confirmed design development fix fixed pending_confirmation intention
  ].freeze

  # Title keys used when creating team-scoped states for the "feature" ticket type
  FEATURE_STATE_TITLES = {
    intention: 'intention',
    doing:     'doing',
    done:      'done',
    declined:  'declined'
  }.freeze

  # Title keys used when creating team-scoped states for the "bug" ticket type
  BUG_STATE_TITLES = {
    pending_confirmation: 'pending_confirmation',
    confirmed:            'confirmed',
    fix:                  'fix',
    fixed:                'fixed',
    accepted:             'accepted',
    declined:             'declined'
  }.freeze

  # Title key of the default "open" system state (team_id=0)
  BACKLOG_TITLE = 'backlog'.freeze

  # Display names for system-seeded states (title column stores the key)
  DISPLAY_NAMES = {
    'backlog'              => 'To-do',
    'doing'                => 'Ongoing',
    'done'                 => 'Done',
    'accepted'             => 'Accepted',
    'canceled'             => 'Cancelled',
    'declined'             => 'Declined',
    'confirmed'            => 'Confirmed',
    'design'               => 'In design',
    'development'          => 'In development',
    'fix'                  => 'Fixing',
    'fixed'                => 'Resolved',
    'pending_confirmation' => 'Pending',
    'intention'            => 'Planned'
  }.freeze

  belongs_to :team
  has_many :ticket_type_state_refs, dependent: :destroy
  has_many :ticket_types, through: :ticket_type_state_refs
  has_many :tickets

  validates :title, presence: { message: 'Title cannot be empty' }, uniqueness: { scope: :team_id, message: 'Ticket status already exists' }
  validates :icon, presence: { message: 'Icon cannot be empty' }
  validates :command,
            uniqueness: { scope: :team_id, message: 'Command already exists' },
            format: { with: Gitskiff::Regex.ticket_state_command_regex, message: 'Command only allows letters or underscores' },
            if: -> { command.present? }
  validate :title_limit_validate

  scope :default_states, -> { where(team_id: SYSTEM_STATE) }

  def to_text
    DISPLAY_NAMES.fetch(title, title)
  end

  alias i18n_title to_text

  def is_system_state?
    self.team_id == SYSTEM_STATE
  end

  def title_limit_validate
    if self.errors[:title].blank? && ApplicationController.helpers.limit_string_length(self.title) > 16
      self.errors.add(:title, 'The status name can have a maximum of 8 Chinese characters or 16 English letters and symbols')
    end
  end

  class << self
    def colors
      %w[ #fe7300 #4a90e2 #8c92a4 #4baf50
          #ec0019 #fd6206 #febc08 #b0d206
          #20c22e #1dbaae #1083d6 #6a06d1
          #b000cf #f1009a #ae6337 #767676
          #1b1c1d #8c6e63 #cebc06 #648a8d ]
    end

    def open_id
      @opened_id ||= self.where(team_id: SYSTEM_STATE, title: 'backlog').first.id
    end

    def started_id
      @started_id ||= self.where(team_id: SYSTEM_STATE, title: 'doing').first.id
    end

    def closed_id
      @closed_id ||= self.where(team_id: SYSTEM_STATE, title: 'done').first.id
    end

    def rejected_id
      @rejected_id ||= self.where(team_id: SYSTEM_STATE, title: 'canceled').first.id
    end

    def default_state_ids
      @default_state_ids ||= TicketState.where(team_id: SYSTEM_STATE).pluck(:id)
    end
  end
end
