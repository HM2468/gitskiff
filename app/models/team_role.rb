# == Schema Information
#
# Table name: team_roles
#
#  id             :integer          not null, primary key
#  description    :text
#  ident          :string           default("custom_role")
#  name           :string
#  permissions_1  :bigint(8)        default(0), not null
#  permissions_2  :bigint(8)        default(0), not null
#  system_default :boolean          default(FALSE)
#  created_at     :datetime
#  updated_at     :datetime
#  team_id        :integer          NULL for the shared system roles
#
# Indexes
#
#  idx_team_roles_system_ident  (ident) UNIQUE WHERE team_id IS NULL
#  idx_team_roles_team_name     (team_id,name)
#

# System roles (owner / manager / maintainer / developer / member / contractor)
# are six shared, read-only rows with team_id NULL. Custom roles belong to one
# team.
class TeamRole < ActiveRecord::Base
  extend TeamBuiltinRoles

  attr_accessor :operator

  belongs_to :team, optional: true
  has_many :team_members, foreign_key: :role_id
  validates :name, presence: { message: 'Cannot be empty!' }, uniqueness: { scope: :team_id, message: 'Not allowed to duplicate!' }
  validates :team_id, presence: true, unless: :system_default
  validate  :name_not_taken_by_system_role, unless: :system_default

  before_update  :prevent_system_role_change
  before_destroy :prevent_system_role_destroy

  # Ladder order: owner 50 → manager 40 → maintainer 30 → developer 20 →
  # member / contractor 10
  SYSTEM_IDENTS = %w[owner manager maintainer developer member contractor].freeze

  DEFAULT_IDENT = 'custom_role'
  OWNER       = 'owner'
  MANAGER     = 'manager'
  MAINTAINER  = 'maintainer'
  DEVELOPER   = 'developer'
  MEMBER      = 'member'
  CONTRACTOR  = 'contractor'

  ADMIN_IDENTS = [ OWNER, MANAGER ].freeze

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

  DISPLAY_NAMES = {
    'owner'       => 'Owner',
    'manager'     => 'Manager',
    'maintainer'  => 'Maintainer',
    'developer'   => 'Developer',
    'member'      => 'Member',
    'contractor'  => 'Contractor'
  }.freeze

  DISPLAY_DESCRIPTIONS = {
    'owner'       => 'Has all permissions within the team. There is only one Owner per team.',
    'manager'     => 'Full read/write access to all team resources. Cannot promote members to Manager or Owner.',
    'maintainer'  => 'Read/write access to all repositories and documents, plus review authority: may merge into protected branches (per branch protection), edit or close any pull request and manage branch protection rules. Cannot change other repository settings, manage members or perform team management operations.',
    'developer'   => 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.',
    'member'      => 'Read/write access to documents and tickets. Read-only access to all repositories.',
    'contractor'  => 'Read-only access to repositories, documents and tickets.'
  }.freeze

  RESOURCE_NAMES = {
    'member'       => 'Member Management',
    'repo'         => 'Repositories',
    'sprint'       => 'Sprint CRUD',
    'team_setting' => 'Team Settings',
    'ticket'       => 'Ticket CRUD',
    'wiki'         => 'Wiki CRUD'
  }.freeze

  RESOURCE_RULE_NAMES = {
    'ticket' => {
      rules: { 'read' => 'View', 'create' => 'New', 'modify_attr' => 'Modify Attribute', 'modify_main' => 'Modify Content', 'destroy' => 'Delete' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'modify_attr' => 'Modify Attribute', 'modify_main' => 'Modify Content', 'destroy' => 'Delete' }
    },
    'repo' => {
      rules: { 'read' => 'View and pull code', 'push' => 'Push Code', 'maintain' => 'Maintain repositories', 'setting' => 'Manage (members, basic settings of repositories)', 'destroy' => 'Allow to delete repositories created by me', 'create' => 'New', 'webhook' => 'Manage web hooks', 'deploy_key' => 'Manage deploy keys', 'lfs' => 'Manage LFS files' },
      global_rules: { 'read' => 'View and pull code', 'push' => 'Push Code', 'maintain' => 'Maintain repositories', 'setting' => 'Manage (members, basic settings of repositories)', 'destroy' => 'Allow deleting any repository within team', 'create' => 'New', 'webhook' => 'Manage web hooks', 'deploy_key' => 'Manage deploy keys', 'lfs' => 'Manage LFS files' }
    },
    'wiki' => {
      rules: { 'read' => 'View', 'create' => 'New', 'update' => 'Edit', 'destroy' => 'Delete', 'setting' => 'Permission settings' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'update' => 'Update', 'destroy' => 'Delete', 'setting' => 'Permission settings' }
    },
    'member' => {
      rules: { 'read' => 'View', 'add_member' => 'Add member', 'destroy' => 'Remove from team', 'setting' => 'Manage (modify remarks, block members, etc.)', 'change_role' => 'Change member role' }
    },
    'sprint' => {
      rules:        { 'read' => 'View', 'create' => 'New', 'update' => 'Edit', 'destroy' => 'Delete' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'update' => 'Edit', 'destroy' => 'Delete' }
    },
    'team_setting' => {
      rules: { 'general' => 'Basic information (name, path, avatar, initial branch)', 'ticket_type' => 'Ticket types',
               'ticket_state' => 'Ticket states', 'ticket_priority' => 'Ticket priorities', 'label' => 'Labels', 'role' => 'Roles',
               'template' => 'Templates', 'webhook' => 'Webhooks', 'cicd' => 'CI/CD integrations' }
    }
  }.freeze

  scope :owner_role, -> { where(ident: OWNER) }
  scope :admin_roles, -> { where('team_roles.ident IN (?)', ADMIN_IDENTS) }
  include TeamRoleRule

  def to_text
    DISPLAY_NAMES.fetch(ident, name)
  end

  def display_description
    DISPLAY_DESCRIPTIONS.fetch(ident, description)
  end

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
    @team_unactive_rules += %w[setting_repo global_setting_repo]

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

  # Converts this role's repo permission bits into a RepoMember access level.
  # Capped at ADMIN: ownership (RepoMember::OWNER) must come from an explicit
  # repo_members record, never from a team role.
  # ADMIN and MAINTAINER require the GLOBAL bits only — local bits mean
  # "related to me" and must not grant team-wide admin/merge power. As a
  # result the builtin developer role (push only) maps to DEVELOPER: pushing /
  # merging into protected branches and editing others' pull requests need the
  # builtin maintainer role or an explicit repo_members promotion.
  # Full mapping table: docs/repo_permissions.md
  def repo_access_level
    return RepoMember::ADMIN      if global_setting_repo?
    return RepoMember::MAINTAINER if global_maintain_repo?
    return RepoMember::DEVELOPER  if push_repo? || global_push_repo?
    return RepoMember::READER     if read_repo? || global_read_repo?

    0
  end

  def validate(resource, rule_value)
    return false if rule_value == 0
    col, offset = TeamRoleRule.column_and_offset_for(resource)
    (self.read_attribute(col).to_i >> offset) & rule_value == rule_value
  end

  def rules_hash
    TeamRole.rules_hash(self)
  end

  def can_enter_repos_bulk_mode
    rules = TeamRole.resource_rules[:repo]
    mask = rules.slice(:destroy, :global_destroy, :setting, :global_setting).values.sum
    col, offset = TeamRoleRule.column_and_offset_for(:repo)
    (self.read_attribute(col).to_i >> offset) & mask > 0
  end

  def rules_json
    rules_hash.to_json
  end

  def self.rules_hash(role = nil)
    r_hash = RULES.deep_dup
    r_hash[:general_function][:name] = 'team access permissions'
    r_hash[:general_function][:description] = [
        { title: 'Related to me', description: 'The configuration permissions take effect on resources related to me or in which I am involved' },
        { title: 'Global data', description: 'Apply the configured permissions to all team resources' }
    ]
    resources_array = r_hash[:general_function][:resources].map do |resource, resource_data|
      resource_data[:key] = resource.to_s
      resource_data[:name] = RESOURCE_NAMES[resource.to_s] || resource.to_s
      resource_data[:checked] = role.present? ? role.public_send("read_#{resource}?", true) : false
      resource_data[:general][:name] = 'Related to me'
      resource_data[:global][:name] = 'Global data'

      rules_array = resource_data[:general][:rules].map do |action, action_data|
        action_data[:key] = action.to_s
        action_data[:name] = RESOURCE_RULE_NAMES.dig(resource.to_s, :rules, action.to_s) || action.to_s
        action_data[:checked] = role.present? ? role.public_send("#{action}_#{resource}?", true) : false
        action_data
      end

      resource_data[:general][:rules] = rules_array

      rules_array = resource_data[:global][:rules].map do |action, action_data|
        action_data[:key] = action.to_s
        action_data[:name] = RESOURCE_RULE_NAMES.dig(resource.to_s, :global_rules, action.to_s) || RESOURCE_RULE_NAMES.dig(resource.to_s, :rules, action.to_s) || action.to_s
        action_data[:checked] = role.present? ? role.public_send("global_#{action}_#{resource}?", true) : false
        action_data
      end

      resource_data[:global][:rules] = rules_array
      resource_data
    end

    r_hash[:general_function][:resources] = resources_array

    resources_array = r_hash[:resident_function][:resources].map do |resource, resource_data|
      resource_data[:key] = resource.to_s
      resource_data[:name] = RESOURCE_NAMES[resource.to_s] || resource.to_s
      rules_array = resource_data[:rules].map do |action, action_data|
        action_data[:key] = action.to_s
        action_data[:name] = RESOURCE_RULE_NAMES.dig(resource.to_s, :rules, action.to_s) || action.to_s
        action_data[:checked] = role.present? ? role.public_send("global_#{action}_#{resource}?", true) : false
        action_data
      end

      resource_data[:rules] = rules_array
      resource_data
    end

    r_hash[:resident_function][:resources] = resources_array

    r_hash[:admin_function][:name] = 'team management permissions'
    resources_array = r_hash[:admin_function][:resources].map do |resource, resource_data|
      resource_data[:key] = resource.to_s
      resource_data[:name] = RESOURCE_NAMES[resource.to_s] || resource.to_s
      rules_array = resource_data[:rules].map do |action, action_data|
        action_data[:key] = action.to_s
        action_data[:name] = RESOURCE_RULE_NAMES.dig(resource.to_s, :rules, action.to_s) || action.to_s
        action_data[:checked] = role.present? ? role.public_send("global_#{action}_#{resource}?", true) : false
        action_data
      end
      resource_data[:rules] = rules_array
      resource_data
    end

    r_hash[:admin_function][:resources] = resources_array
    r_hash[:admin_function][:checked] = role.present? ? role.global_admin_team? : false
    r_hash.delete(:hide_function)
    r_hash
  end

  def update_rules(json)
    rules_hash = JSON.parse(json)
    p1 = self.permissions_1.to_i
    p2 = self.permissions_2.to_i

    if rules_hash['general_function'].present?
      p1, p2 = apply_general_params(rules_hash['general_function']['resources'], p1, p2)
    end

    if rules_hash['resident_function'].present?
      p1, p2 = apply_resident_params(rules_hash['resident_function']['resources'], p1, p2)
    end

    if rules_hash['admin_function'].present?
      admin_team = rules_hash['admin_function'].delete('checked')
      hide_val = RULES[:hide_function][:resources][:team][:rules][:admin][:value]
      _, team_offset = TeamRoleRule.column_and_offset_for(:team)
      shifted = hide_val << team_offset
      if admin_team
        p2 |= shifted
      else
        p2 &= ~shifted
      end
      p1, p2 = apply_admin_params(rules_hash['admin_function']['resources'], p1, p2)
    end

    update(permissions_1: p1, permissions_2: p2)
  end

  def apply_general_params(resources, p1, p2)
    resources.each do |resource_data|
      resource = resource_data['key'].to_sym
      col, offset = TeamRoleRule.column_and_offset_for(resource)
      current = (col == :permissions_1 ? p1 : p2)

      if resource_data['general'].present?
        resource_data['general']['rules'].each do |action_data|
          action = action_data['key'].to_sym
          val = RULES[:general_function][:resources][resource]&.dig(:general, :rules, action, :value)
          next unless val
          shifted = val << offset
          if action_data['checked']
            current |= shifted
          else
            current &= ~shifted
          end
        end
      end

      if resource_data['global'].present?
        resource_data['global']['rules'].each do |action_data|
          action = action_data['key'].to_sym
          val = RULES[:general_function][:resources][resource]&.dig(:global, :rules, action, :value)
          next unless val&.nonzero?
          shifted = val << offset
          if action_data['checked']
            current |= shifted
          else
            current &= ~shifted
          end
        end
      end

      col == :permissions_1 ? p1 = current : p2 = current
    end
    [ p1, p2 ]
  end

  def apply_resident_params(resources, p1, p2)
    resources.each do |resource_data|
      resource = resource_data['key'].to_sym
      col, offset = TeamRoleRule.column_and_offset_for(resource)
      current = (col == :permissions_1 ? p1 : p2)

      resource_data['rules'].each do |action_data|
        action = action_data['key'].to_sym
        val = RULES[:resident_function][:resources][resource]&.dig(:rules, action, :value)
        next unless val
        shifted = val << offset
        if action_data['checked']
          current |= shifted
        else
          current &= ~shifted
        end
      end

      col == :permissions_1 ? p1 = current : p2 = current
    end
    [ p1, p2 ]
  end

  def apply_admin_params(resources, p1, p2)
    resources.each do |resource_data|
      resource = resource_data['key'].to_sym
      col, offset = TeamRoleRule.column_and_offset_for(resource)
      current = (col == :permissions_1 ? p1 : p2)

      resource_data['rules'].each do |action_data|
        action = action_data['key'].to_sym
        val = RULES[:admin_function][:resources][resource]&.dig(:rules, action, :value)
        next unless val
        shifted = val << offset
        if action_data['checked']
          current |= shifted
        else
          current &= ~shifted
        end
      end

      col == :permissions_1 ? p1 = current : p2 = current
    end
    [ p1, p2 ]
  end

  # Builds [permissions_1, permissions_2] from checked actions, e.g.
  #   { 'general'  => { 'repo' => %w[read push] },
  #     'global'   => { 'repo' => %w[read] },
  #     'resident' => { 'member' => %w[read] },
  #     'admin'    => { 'team_setting' => %w[general] } }
  # Unknown resources / actions are ignored. Dependencies are filled in:
  # any general_function action turns on the resource's local read switch,
  # `rely` actions are added within their section, and any admin action
  # turns on the team admin master switch.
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

  def i18n_name
    to_text || name
  end

  private

  # Custom roles must not be confused with a system role in any locale.
  def name_not_taken_by_system_role
    return if name.blank?

    reserved = DISPLAY_NAMES.values + SYSTEM_IDENTS.product(I18n.available_locales).map { |ident, locale|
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
