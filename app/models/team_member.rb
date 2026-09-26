# == Schema Information
#
# Table name: team_members(Team members)
#
#  id            :integer          not null, primary key
#  active        :boolean          default(TRUE)
#  auth_source   :integer          default(0)
#  block_message :string
#  block_status  :string
#  expired_at    :datetime
#  insert_type   :integer          default(0), not null
#  intro         :text
#  remark        :string
#  created_at    :datetime
#  updated_at    :datetime
#  role_id       :integer          default(0)
#  team_id       :integer
#  user_id       :integer
#
# Indexes
#
#  idx_team_members_expired_at_auth_source  (expired_at,auth_source)
#  idx_team_members_team_role_id            (team_id,role_id)
#  idx_team_members_user                    (user_id)
#

class TeamMember < ActiveRecord::Base
  enum :block_status, {
    admin_blocked:            'admin_blocked',
    password_expired:         'password_expired',
    login_attempts_exceeded:  'login_attempts_exceeded',
    suspicious_login:         'suspicious_login'
  }, prefix: :blocked_by, allow_nil: true

  attr_accessor :update_by, :updated_by_id

  belongs_to :user
  belongs_to :team, class_name: 'Team', foreign_key: 'team_id'
  belongs_to :team_role, foreign_key: :role_id
  has_many :emails, primary_key: :user_id, foreign_key: :user_id

  scope :members,                   -> { joins(:team_role).where('"team_roles".team_rule = 0') }
  scope :members_without_contractors, -> { joins(:team_role).where('"team_roles".ident != :om and "team_roles".team_rule = 0', om: TeamRole::CONTRACTOR) }
  scope :contractor_members,        -> { joins(:team_role).where(team_roles: { ident: TeamRole::CONTRACTOR }) }
  scope :all_admins,                -> { joins(:team_role).where('"team_roles".team_rule = 1') }
  scope :blocked_membres,           -> { where(active: false) }

  validate  :team_role_validate
  validates :user_id, :team_id, presence: true
  validates :team_id, uniqueness: { scope: :user_id }
  validates :remark, presence: true,
                     length: { maximum: 191 },
                     if: -> { remark_changed? }

  before_save :set_admin

  after_commit :add_access_log, on: :update

  after_destroy do
    team.wiki_entry_permissions.where(target_type: 'User', target_id: user_id).destroy_all

    EventBus.publish('team.member_removed',
      actor:    update_by,
      subject:  team,
      team:,
      metadata: { member_user_id: user_id, action: 'remove' })
  end

  def block
    update_column(:active, false)
  end

  def activate
    update_column(:active, true)
  end

  def inactive?
    !active?
  end

  def block!(current_user, status = nil, msg = nil)
    return false if self.user_id == team.owner_id
    self.block
    self.update(block_message: msg, block_status: status) if status.present? && msg.present?
    user = self.user
    EventBus.publish('team.member_changed',
      actor:    current_user,
      subject:  team,
      team:,
      metadata: { member_user_id: user.id, action: 'block' })
    true
  end

  def activate!(current_user)
    self.activate
    user = self.user
    self.update(block_message: nil, block_status: nil)
    EventBus.publish('team.member_changed',
      actor:    current_user,
      subject:  team,
      team:,
      metadata: { member_user_id: user.id, action: 'activate' })
    true
  end

  def block?
    !active?
  end

  def add_access_log
    if self.previous_changes.has_key?(:role_id)
      team_role_was = TeamRole.find_by_id(self.previous_changes[:role_id].first)
      return unless team_role_was

      EventBus.publish('team.member_role_changed',
        actor:    update_by,
        subject:  team,
        team:,
        metadata: { member_user_id: user.id, action: 'change_role' })
    end
  end

  def contractor?
    team_role&.ident == TeamRole::CONTRACTOR
  end

  def access_level_name
    self.team_role.name
  end

  def is_admin?
    self.team_role.global_admin_team?
  end

  # System roles are shared (team_id NULL); custom roles must be this team's.
  def team_role_validate
    return errors.add(:role_id, 'Invalid team role') if team_role.blank?

    errors.add(:role_id, 'Invalid team role') unless team_role.team_id.nil? || team_role.team_id == team_id
  end

  def set_admin
    nil
  end

  def add_team_introduction
    Rails.cache.set("add_team_introduction_#{self.user_id}:#{self.team_id}", true)
  end


  class << self
    def active_member(user)
      members = TeamMember.where(user_id: user.id, active: false, block_status: 'password_expired')
      members.each do |member|
        member.activate
        member.update(block_message: nil, block_status: nil)
      end
    end
  end
end
