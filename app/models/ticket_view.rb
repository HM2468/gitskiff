# frozen_string_literal: true

# == Schema Information
#
# Table name: ticket_views
#
#  id              :bigint(8)        not null, primary key
#  display_type    :string
#  mode            :string
#  sort_direction  :string
#  sort_field      :string
#  title           :string           not null
#  type_category   :integer          default(0), not null
#  visibility      :string           default("private"), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  creator_id      :integer          not null
#  custom_field_id :integer          default(0)
#  team_id         :integer          not null
#
# Indexes
#
#  index_ticket_views_on_creator_id                                (creator_id)
#  index_ticket_views_on_team_id_and_type_category_and_visibility  (team_id,type_category,visibility)
#
class TicketView < ActiveRecord::Base
  enum :visibility, { system_default: 'system', private: 'private', public: 'public' }, prefix: :visibility

  belongs_to :team, optional: true
  include NullableTeam
  belongs_to :creator, class_name: 'User', foreign_key: :creator_id
  has_many :conditions,    class_name: 'TicketViewCondition',  foreign_key: :ticket_view_id, dependent: :delete_all
  has_many :user_settings, class_name: 'TicketViewSetting',    foreign_key: :ticket_view_id, dependent: :delete_all

  validates :team_id, :creator_id, presence: true
  validates :title, presence: true, length: { maximum: 191 }

  MAXIMUM_PERSONAL = 50

  DESC          = 'desc'
  ASC           = 'asc'
  DIRECTIONS    = [ DESC, ASC ].freeze
  SORT_FIELDS   = %w[created_at updated_at deadline finished_at started_at priority plan_started_at].freeze
  TREE          = 'tree'
  TILE          = 'tile'
  MODES         = [ TREE, TILE ].freeze
  LIST          = 'list'
  TABLE         = 'table'
  CALENDAR      = 'calendar'
  KANBAN_STATES  = 'kanban_states'
  KANBAN_TYPES   = 'kanban_types'
  KANBAN_MEMBERS = 'kanban_members'
  KANBAN_LABELS  = 'kanban_labels'
  DISPLAY_TYPES = [ LIST, TABLE, CALENDAR, KANBAN_STATES, KANBAN_TYPES, KANBAN_MEMBERS, KANBAN_LABELS ].freeze

  scope :system_defaults,  -> { where(team_id: 0).visibility_system_default }
  scope :search_item,      ->(title) { where('ticket_views.title LIKE ?', "%#{title}%") }

  before_save do
    self.title = title.strip_emoji if title_changed?
  end

  def self.my_views(target, user, type_category = 0)
    team_id = target.is_a?(Team) ? target.id : target.team_id
    team_views = where(team_id:, type_category:)

    ids  = system_defaults.pluck(:id)
    ids += team_views.visibility_public.pluck(:id)
    ids += team_views.where(creator_id: user.id).pluck(:id)
    where(id: ids.uniq)
  end

  def self.all_tickets_view_id
    find_by(team_id: 0, title: 'ticket_all')&.id
  end

  private

  def validate_count
    return unless new_record?
    count = TicketView.where(team_id:, creator_id:, type_category:).count
    errors.add(:base, ('A user can create a maximum of %{max} views' % { max: MAXIMUM_PERSONAL })) if count >= MAXIMUM_PERSONAL
  end

  def validate_title_uniqueness
    return unless title_changed? || visibility_changed?
    scope = { team_id:, type_category:, visibility:, title: }
    scope[:creator_id] = creator_id if visibility_private?
    errors.add(:title, 'View with the same name already exists') if TicketView.where(scope).exists?
  end
end
