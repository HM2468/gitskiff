# == Schema Information
#
# Table name: members(Team members)
#
#  id             :integer          not null, primary key
#  access_level   :integer
#  active         :boolean          default(TRUE)
#  auth_source    :integer          default(0)
#  block_message  :string(191)
#  block_status   :string
#  expired_at     :datetime
#  insert_type    :integer          default(0), not null
#  intro          :text
#  remark         :string(255)
#  type           :string(191)
#  created_at     :datetime
#  updated_at     :datetime
#  role_id        :integer          default(0)
#  team_id        :integer
#  user_id        :integer
#
# Indexes
#
#  index_members_on_expired_at_and_auth_source  (expired_at,auth_source)
#  index_members_on_team_id_and_role_id         (team_id,role_id)
#

class TeamMember < ApplicationRecord
  self.table_name = 'members'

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

  scope :get_access,                ->(access) { where('"members".access_level >= ?', access) }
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

  after_create do
    team.member_histories.find_by(user_id:)&.destroy
    user.information.update(oauth_scopes: team.oauth_scopes) if team.oauth_scopes
  end

  after_commit :add_access_log, on: :update
  after_commit :expire_teams_cache, :expire_member_ids_set_cache

  after_destroy do
    team.wiki_entry_permissions.where(target_type: 'User', target_id: user_id).destroy_all
    user.information.update(oauth_scopes: nil) if team.oauth_scopes
    user.search_templates.where(team_id: team.id).delete_all

    Notification::DispatchJob.perform_later(:team, action: :act_member, team: team_id,
      actor: update_by.try(:id), act: :remove, recipient: user_id)
  end

  after_commit on: :create do
    if team.team_info.message_content.present?
      message_params = {
        from_user_id: team.owner_id,
        to_user_id: user_id,
        message_type: 'direct',
        content: team.team_info.message_content.html_safe
      }
      UserMessage.create(message_params)
    end
    Notify.delay.team_quick_start(self)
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

  def block!( current_user, status = nil, msg = nil)
    return false if self.user_id == team.owner_id
    self.block
    self.update(block_message: msg, block_status: status) if status.present? && msg.present?
    user = self.user
    TeamLog.add_log(current_user, user, self.team, TeamLog::BLOCK, user.name)
    Notification::DispatchJob.perform_later(:team, action: :act_member, team: team.id,
                                      actor: current_user.id, act: :block, recipient: user.id)
    true
  end

  def activate!(current_user)
    self.activate
    user = self.user
    self.update(block_message: nil, block_status: nil)
    TeamLog.add_log(current_user, user, self.team, TeamLog::UNBLOCK, user.name)
    Notification::DispatchJob.perform_later(:team, action: :act_member, team: team.id,
                                      actor: current_user.id, act: :activate, recipient: user.id)
    true
  end

  def block?
    !active?
  end

  def add_access_log
    if self.previous_changes.has_key?(:role_id)
      team_role_was = TeamRole.find_by_id(self.previous_changes[:role_id].first)
      return unless team_role_was

      TeamLog.add_log(update_by, self, self.team, TeamLog::UPDATE, "#{self.user.name},#{self.team_role.name}")
      Notification::DispatchJob.perform_later(:team, action: :act_member, team: team.id,
                                       actor: update_by.try(:id), act: :change_role, recipient: user.id)
    end
  end

  def contractor?
    @contractor_role_id ||= Rails.cache.fetch("@team_contractor_role_#{team_id}@") do
      team.team_roles.find_by(ident: TeamRole::CONTRACTOR)&.id
    end
    self.role_id == @contractor_role_id.to_i
  end

  def access_level_name
    self.team_role.name
  end

  def is_admin?
    self.team_role.global_admin_team?
  end

  def team_role_validate
    errors.add(:role_id, 'Invalid team role') if self.team_role.blank?
  end

  def set_admin
    nil
  end

  def add_team_introduction
    Rails.cache.set("add_team_introduction_#{self.user_id}:#{self.team_id}", true)
  end

  def expire_teams_cache
    TeamMember.expire_teams_cache(user_id)
  end

  def expire_member_ids_set_cache
    TeamMember.expire_member_ids_set_cache(team_id)
  end

  class << self
    def active_member(user)
      members = TeamMember.where(user_id: user.id, active: false, block_status: 'password_expired')
      members.each do |member|
        member.activate
        member.update(block_message: nil, block_status: nil)
      end
    end

    def teams_cache_key(user_id)
      "user_#{user_id}_user_teams_key"
    end

    def expire_teams_cache(user_id)
      Rails.cache.delete(teams_cache_key(user_id))
    end

    def teams_ids_with_cache(user)
      Rails.cache.fetch(teams_cache_key(user.id), expires_in: 1.day) do
        user.teams.pluck(:id)
      end
    end

    def teams_count_with_cache(user)
      teams_ids_with_cache(user).size
    end

    def teams_with_cache(user)
      begin
        retries ||= 0
        Team.find(teams_ids_with_cache(user))
      rescue ActiveRecord::RecordNotFound
        expire_teams_cache(user.id)
        retry if (retries += 1) < 2
      end
    end

    def member_ids_set_cache_key(team_id)
      "team_#{team_id}_member_user_ids_set_key"
    end

    def expire_member_ids_set_cache(team_ids)
      keys = Array(team_ids).map { |id| member_ids_set_cache_key(id) }
      Rails.cache.delete_multi(keys) if keys.present?
    end

    def member_ids_set_with_cache(team_id)
      Rails.cache.fetch(member_ids_set_cache_key(team_id), expires_in: 1.day) do
        where(team_id:).select(:id, :user_id).map { |m| [ m.id, m.user_id ] }
      end
    end
  end
end
