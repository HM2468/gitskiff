# == Schema Information
#
# Table name: team_roles
#
#  id                :integer          not null, primary key
#  description       :text
#  ident             :string           default("custom_role")
#  name              :string
#  permissions_1     :bigint(8)        default(0), not null
#  permissions_2     :bigint(8)        default(0), not null
#  repo_access_level :integer          default(0), not null
#  system_default    :boolean          default(FALSE)
#  created_at        :datetime
#  updated_at        :datetime
#  team_id           :integer          NULL for the shared system roles
#
# Indexes
#
#  idx_team_roles_system_ident  (ident) UNIQUE WHERE team_id IS NULL
#  idx_team_roles_team_name     (team_id,name)
#

# System roles (owner / manager / maintainer / developer / member / contractor)
# are six shared, read-only rows with team_id NULL. Custom roles belong to one
# team.
#
# A role holds its content permissions as bits (TeamRoleRule: tickets,
# knowledge base, sprints, member and team management) and its repository
# access as ONE repository role: repo_access_level is a RepoMember level
# (Repo Viewer 10 … Repo Owner 50; 0 = none) that applies to every repository
# of the team as a whole. Repository gates read that level only, never a bit
# (docs/design/repo_permissions.md).
class TeamRole < ActiveRecord::Base
  extend TeamBuiltinRoles

  attr_accessor :operator

  # Ladder order: owner 50 → manager 40 → maintainer 30 → developer 20 →
  # member 10; contractor holds no repository level (0), it is no repository
  # member
  SYSTEM_IDENTS = %w[owner manager maintainer developer member contractor].freeze

  DEFAULT_IDENT = 'custom_role'
  OWNER       = 'owner'
  MANAGER     = 'manager'
  MAINTAINER  = 'maintainer'
  DEVELOPER   = 'developer'
  MEMBER      = 'member'
  CONTRACTOR  = 'contractor'

  ADMIN_IDENTS = [ OWNER, MANAGER ].freeze

  # The repository tiers a team role may hold — all six RepoMember levels,
  # No access (0) included: the options of the role form's dropdown
  REPO_LEVELS = RepoMember.access_levels.values.freeze

  belongs_to :team, optional: true
  has_many :team_members, foreign_key: :role_id
  validates :name, presence: { message: 'Cannot be empty!' }, uniqueness: { scope: :team_id, message: 'Not allowed to duplicate!' }
  validates :team_id, presence: true, unless: :system_default
  validates :repo_access_level, inclusion: { in: REPO_LEVELS }
  validate  :name_not_taken_by_system_role, unless: :system_default

  before_update  :prevent_system_role_change
  before_destroy :prevent_system_role_destroy

  scope :system_roles, -> { where(team_id: nil) }
  # Shared system roles plus the team's own custom roles.
  scope :for_team, ->(team) { where(team_id: [ nil, team.id ]) }

  # System roles in ladder order (SYSTEM_IDENTS), then custom roles by id:
  # ids differ between a fresh install and one that ran the seed again later.
  LADDER_ORDER = Arel.sql(
    "CASE WHEN team_roles.team_id IS NULL THEN 0 ELSE 1 END, " \
    "ARRAY_POSITION(ARRAY[#{SYSTEM_IDENTS.map { |ident| "'#{ident}'" }.join(', ')}], team_roles.ident), team_roles.id"
  ).freeze
  scope :ladder_order, -> { order(LADDER_ORDER) }

  def self.system(ident)
    system_roles.find_by!(ident:)
  end

  scope :owner_role, -> { where(ident: OWNER) }
  scope :admin_roles, -> { where('team_roles.ident IN (?)', ADMIN_IDENTS) }
  include TeamRoleRule

  def self.resource_rules
    return @rules if @rules.present?
    @rules = {}
    RULES[:general_function][:resources].each do |resource, types|
      @rules[resource] ||= {}
      types[:general][:rules].each do |action, value|
        @rules[resource][action] = value[:value]
      end

      types[:global][:rules].each do |action, value|
        @rules[resource]["global_#{action}".to_sym] = value[:value]
      end
    end

    RULES[:resident_function][:resources].each do |resource, actions|
      @rules[resource] ||= {}
      actions[:rules].each do |action, value|
        @rules[resource][action] = 0
        @rules[resource]["global_#{action}".to_sym] = value[:value]
      end
    end

    # global_admin_team?
    RULES[:hide_function][:resources].each do |resource, actions|
      @rules[resource] ||= {}
      actions[:rules].each do |action, value|
        @rules[resource][action] = 0
        @rules[resource]["global_#{action}".to_sym] = value[:value]
      end
    end

    # global_admin_user?
    RULES[:admin_function][:resources].each do |resource, actions|
      @rules[resource] ||= {}
      actions[:rules].each do |action, value|
        @rules[resource][action] = 0
        @rules[resource]["global_#{action}".to_sym] = value[:value]
      end
    end
    @rules
  end

  def self.admin_rules
    admin_rules = []
    RULES[:admin_function][:resources].each do |resource, actions|
      actions[:rules].each do |action, v|
        admin_rules << "#{action}_#{resource}".to_sym
      end
    end
    admin_rules + [ :admin_team ]
  end

  def self.team_unactive_rules
    return @team_unactive_rules if @team_unactive_rules.present?
    @team_unactive_rules = []
    RULES[:general_function][:resources].each do |resource, types|
      types[:general][:rules].each do |action, value|
        @team_unactive_rules << "#{action}_#{resource}" if action =~ /^(read|destroy)/
      end

      types[:global][:rules].each do |action, value|
        @team_unactive_rules << "global_#{action}_#{resource}" if action =~ /^(read|destroy)/
      end
    end

    RULES[:resident_function][:resources].each do |resource, actions|
      actions[:rules].each do |action, value|
        @team_unactive_rules  << "#{action}_#{resource}"
        @team_unactive_rules  << "global_#{action}_#{resource}"
      end
    end

    RULES[:hide_function][:resources].each do |resource, actions|
      actions[:rules].each do |action, value|
        @team_unactive_rules  << "#{action}_#{resource}"
        @team_unactive_rules  << "global_#{action}_#{resource}"
      end
    end

    RULES[:admin_function][:resources].each do |resource, actions|
      actions[:rules].each do |action, value|
        if [ :add_member ].exclude?(action)
          @team_unactive_rules  << "#{action}_#{resource}"
          @team_unactive_rules  << "global_#{action}_#{resource}"
        end
      end
    end
    @team_unactive_rules
  end

  # read_ticket?
  # global_read_ticket?
  # global_admin_team?
  resource_rules.each do |resource, rules|
    rules.each do |action, rule|
      define_method "#{action}_#{resource}?" do |show = false|
        if show || resource == :team || (RULES[:admin_function][:resources].keys.exclude?(resource) && action == :read) || (action == :global_read && resource == :member)
          validate(resource, rule)
        elsif RULES[:general_function][:resources].keys.include?(resource)
          validate(resource, rule) && validate(resource, rules[:read])
        else
          validate(resource, rule) && global_admin_team?
        end
      end
    end
  end

  # The repository tier as a RepoMember access_levels key (none, reader,
  # developer, maintainer, admin, owner) — the API v2 vocabulary
  def repo_access_level_key
    RepoMember.access_levels.key(repo_access_level.to_i)
  end

  def validate(resource, rule_value)
    return false if rule_value == 0
    col, offset = TeamRoleRule.column_and_offset_for(resource)
    (self.read_attribute(col).to_i >> offset) & rule_value == rule_value
  end

  # Builds [permissions_1, permissions_2] from checked actions, e.g.
  #   { 'general'  => { 'ticket' => %w[read create] },
  #     'global'   => { 'ticket' => %w[read] },
  #     'resident' => { 'member' => %w[read] },
  #     'admin'    => { 'team_setting' => %w[general] } }
  # Unknown resources / actions are ignored. Dependencies are filled in:
  # any general_function action turns on the resource's local read switch,
  # `rely` actions are added within their section, and any admin action
  # turns on the team admin master switch. The repository role is not a bit
  # resource; the role form picks it from its own dropdown (repo_access_level).
  def self.permissions_from_actions(checked)
    checked = checked.to_h.transform_values { |v| v.to_h.transform_values { |a| Array(a).map(&:to_sym) } }
    p1, p2 = 0, 0

    RULES[:general_function][:resources].each do |resource, types|
      local  = with_relied(types[:general][:rules], checked.dig('general', resource.to_s))
      global = with_relied(types[:global][:rules],  checked.dig('global',  resource.to_s))
      local |= [ :read ] if (local + global).any?
      p1, p2 = apply_rule(resource, p1, p2, user_actions: local, global_actions: global)
    end

    RULES[:resident_function][:resources].each do |resource, types|
      actions = Array(checked.dig('resident', resource.to_s)) & types[:rules].keys
      p1, p2 = apply_rule(resource, p1, p2, user_actions: actions)
    end

    any_admin = false
    RULES[:admin_function][:resources].each do |resource, types|
      actions = Array(checked.dig('admin', resource.to_s)) & types[:rules].keys
      any_admin ||= actions.any?
      p1, p2 = apply_rule(resource, p1, p2, user_actions: actions)
    end
    p1, p2 = apply_rule(:team, p1, p2, hide_actions: [ :admin ]) if any_admin

    [ p1, p2 ]
  end

  def self.with_relied(rules, actions)
    actions = Array(actions) & rules.keys
    actions.flat_map { |action| [ action, *Array(rules[action][:rely]) ] }.uniq & rules.keys
  end
  private_class_method :with_relied

  def can_add_to_team?(target_role)
    if self.system_default && target_role.system_default
      case ident
      when TeamRole::MANAGER
        [ TeamRole::MAINTAINER, TeamRole::DEVELOPER, TeamRole::MEMBER, TeamRole::CONTRACTOR ].include?(target_role.ident)
      when TeamRole::OWNER
        true
      else
        false
      end
    else
      true
    end
  end

  private

  # Custom roles must not be confused with a system role in any locale.
  def name_not_taken_by_system_role
    return if name.blank?

    reserved = SYSTEM_IDENTS + SYSTEM_IDENTS.product(I18n.available_locales).map { |ident, locale|
      I18n.t("teams.settings.roles.builtin.#{ident}.name", locale:, default: '')
    }
    return unless reserved.compact_blank.map(&:downcase).include?(name.strip.downcase)

    errors.add(:name, :taken_by_system_role)
  end

  def prevent_system_role_change
    return unless system_default_was

    errors.add(:base, :system_role_readonly)
    throw :abort
  end

  def prevent_system_role_destroy
    return unless system_default

    errors.add(:base, :system_role_readonly)
    throw :abort
  end
end
