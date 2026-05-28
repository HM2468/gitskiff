# == Schema Information
#
# Table name: team_roles
#
#  id                      :integer          not null, primary key
#  access_rule             :integer          default(1)
#  automation_rule         :integer          default(0)
#  case_config_rule        :integer          default(0)
#  description             :text
#  doc_rule                :integer          default(0)
#  emergency_log_rule      :integer          default(0)
#  emergency_rule          :integer          default(0)
#  enterprise_rule         :integer          default(0)
#  event_rule              :integer          default(0)
#  git_lfs_rule            :integer          default(0)
#  group_rule              :integer          default(0)
#  hook_rule               :integer          default(0)
#  ident                   :string(191)      default("custom_role")
#  info_rule               :integer          default(0)
#  ip_restrictions_rule    :integer          default(0)
#  key_rule                :integer          default(0)
#  label_manage_rule       :integer          default(0)
#  log_rule                :integer          default(0)
#  member_rule             :integer          default(0)
#  message_rule            :integer          default(0)
#  name                    :string(191)
#  notice_rule             :integer          default(0)
#  order_rule              :integer          default(0)
#  project_config_rule     :integer          default(0)
#  project_mgmt_rule       :integer          default(0)
#  pull_request_rule       :integer          default(0)
#  repo_rule               :integer          default(0)
#  role_rule               :integer          default(0)
#  security_rule           :integer          default(0)
#  statistic_rule          :integer          default(0)
#  system_default          :boolean          default(FALSE)
#  test_plan_rule          :integer          default(0)
#  test_repository_rule    :integer          default(0)
#  ticket_rule             :integer          default(0)
#  ticket_type_status_rule :integer          default(0)
#  created_at              :datetime
#  updated_at              :datetime
#  team_id                 :integer          default(0), not null
#
# Indexes
#
#  index_team_roles_on_id_name  (team_id,name)
#

class TeamRole < ActiveRecord::Base
  extend TeamDefaultRole

  attr_accessor :operator

  belongs_to :team
  has_many :team_members, foreign_key: :role_id
  has_many :project_component_role_refs, foreign_key: :role_id, dependent: :delete_all
  validates :name, presence: { message: 'Cannot be empty!' }, uniqueness: { scope: :team_id, message: 'Not allowed to duplicate!' }

  has_many :workflow_auths, -> { where(auth_type: 'team_role') }, foreign_key: :auth_id, class_name: 'WorkflowAuth', dependent: :delete_all

  SYSTEM_IDENTS = %w[viewer customer member outsourced_member human_resources admin super_admin team_owner].freeze

  DEFAULT_IDENT = 'custom_role'
  VIEWER = 'viewer'
  CUSTOMER = 'customer'
  MEMBER = 'member'
  OUTSOURCED_MEMBER = 'outsourced_member'
  HUMAN_RESOURCES = 'human_resources'
  ADMIN = 'admin'
  SUPER_ADMIN = 'super_admin'
  TEAM_OWNER = 'team_owner'

  ADMIN_IDENTS = [ HUMAN_RESOURCES, ADMIN, SUPER_ADMIN, TEAM_OWNER ]

  DISPLAY_NAMES = {
    'viewer'            => 'Customer',
    'customer'          => 'Customer',
    'member'            => 'Regular Member',
    'outsourced_member' => 'Outsourced Member',
    'human_resources'   => 'HR Administrator',
    'admin'             => 'Administrator',
    'super_admin'       => 'Super Administrator',
    'team_owner'        => 'Team Owner'
  }.freeze

  DISPLAY_DESCRIPTIONS = {
    'viewer'            => 'Cannot access team pages, but can join team repositories and only access repository content on community pages',
    'customer'          => 'Cannot access team pages, but can join team repositories and only access repository content on community pages',
    'member'            => 'Includes Outsourced Member permissions, can view team member list and internal open-source repositories, no team management permissions',
    'outsourced_member' => 'Can only view and edit data related to this member',
    'human_resources'   => 'Includes Regular Member permissions, can manage team members',
    'admin'             => 'Includes HR Administrator permissions, can manage repositories',
    'super_admin'       => 'Team creator defaults to Super Administrator, includes Administrator permissions and can assign Administrators',
    'team_owner'        => 'Has all permissions within the team'
  }.freeze

  RESOURCE_NAMES = {
    'ticket'             => 'Backlog',
    'pull_request'      => 'Pull Request',
    'project'           => 'Repo',
    'repo'              => 'Repositories',
    'repo_group'        => 'Repository Group',
    'ip_restrictions'   => 'IP settings',
    'doc'               => 'Wiki',
    'member'            => 'Member',
    'statistic'         => 'Stats',
    'log'               => 'Operation log',
    'emergency_log'     => 'Alarm record',
    'git_lfs'           => 'Git LFS',
    'order'             => 'Order invoice management',
    'hook'              => 'WebHooks',
    'key'               => 'Deploy Public Key',
    'ticket_type_status' => 'Backlog settings',
    'automation'        => 'Automated configuration',
    'label_manage'      => 'Label',
    'project_config'    => 'Repo configuration',
    'info'              => 'team information settings',
    'role'              => 'Role configuration'
  }.freeze

  RESOURCE_RULE_NAMES = {
    'ticket' => {
      rules: { 'read' => 'View', 'create' => 'New', 'modify_attr' => 'Modify Attribute', 'modify_main' => 'Modify Content', 'destroy' => 'Delete' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'modify_attr' => 'Modify Attribute', 'modify_main' => 'Modify Content', 'destroy' => 'Delete' }
    },
    'pull_request' => {
      rules: { 'read' => 'View', 'create' => 'New', 'modify' => 'Modify', 'merge' => 'Merge', 'close' => 'Closed' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'modify' => 'Modify', 'merge' => 'Merge', 'close' => 'Closed' }
    },
    'project' => {
      rules: { 'read' => 'View', 'create' => 'New', 'destroy' => 'Allow me to delete created repos', 'setting' => 'Manage repos I created (member management, modify description).' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'destroy' => 'Allow to delete any repo', 'setting' => 'Manage any repo (member management, modify description)' }
    },
    'repo' => {
      rules: { 'read' => 'View', 'create' => 'New', 'destroy' => 'Allow to delete repositories created by me', 'setting' => 'Manage (members, basic settings of repositories)', 'open_source' => 'Repository open source management', 'pull' => 'Pull Code', 'push' => 'Push Code', 'read_internal_source' => 'Access to internal open-source repositories', 'merge_pr' => 'Merge Pull Request' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'destroy' => 'Allow deleting any repository within team', 'setting' => 'Manage (members, basic settings of repositories)', 'open_source' => 'Repository open source management', 'pull' => 'Pull Code', 'push' => 'Push Code', 'read_internal_source' => 'Access to internal open-source repositories', 'merge_pr' => 'Merge Pull Request' }
    },
    'repo_group' => {
      rules: { 'read' => 'View', 'create' => 'New Repository Group', 'destroy' => 'Allow deleting Repository Groups created by me', 'setting' => 'Management (Members, Repository Group Basic Settings)' },
      global_rules: { 'read' => 'View', 'create' => 'New Repository Group', 'destroy' => 'Allow any Repository Group within team', 'setting' => 'Management (Members, Repository Group Basic Settings)' }
    },
    'ip_restrictions' => {
      rules: { 'read' => 'View', 'read_project' => 'View repo IP whitelist/blacklist', 'update_project' => 'Set repo IP whitelist/blacklist', 'read_repo' => 'View repository IP whitelist/blacklist', 'update_repo' => 'Set repository IP whitelist/blacklist' }
    },

    'doc' => {
      rules: { 'read' => 'View', 'create' => 'New', 'update' => 'Edit', 'destroy' => 'Delete', 'setting' => 'Permission settings', 'download' => 'Export' },
      global_rules: { 'read' => 'View', 'create' => 'New', 'update' => 'Update', 'destroy' => 'Delete', 'setting' => 'Permission settings', 'download' => 'Export' }
    },
    'member' => {
      rules: { 'read' => 'View', 'add_member' => 'Add member', 'add_other_team_member' => 'Add members from other companies', 'destroy' => 'Remove from team', 'setting' => 'Manage (modify remarks, block members, etc.)', 'change_role' => 'Change member role' }
    },
    'statistic'         => { rules: { 'read' => 'View' } },
    'log'               => { rules: { 'read' => 'View' } },
    'emergency_log'     => { rules: { 'read' => 'View' } },
    'git_lfs'           => { rules: { 'read' => 'View' } },
    'order'             => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'hook'              => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'key'               => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'ticket_type_status' => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'automation'        => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'label_manage'      => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'project_config'    => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'info'              => { rules: { 'read' => 'View', 'setting' => 'Settings' } },
    'role'              => { rules: { 'read' => 'View', 'setting' => 'Settings', 'export' => 'Export role permissions' } }
  }.freeze

  scope :super_admin, -> { where(ident: SUPER_ADMIN) }
  scope :admin_roles, -> { where('team_roles.ident IN (?)', ADMIN_IDENTS) }
  scope :admin_order_roles, -> { where('team_roles.order_rule & :rule = :rule', rule: RULES[:admin_function][:resources][:order][:rules][:setting][:value]) }
  include TeamRoleRule

  after_commit :create_team_log, on: [ :create, :destroy ]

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
        @team_unactive_rules << "#{action}_#{resource}" if action =~ /^(read|destroy|pull)/
      end

      types[:global][:rules].each do |action, value|
        @team_unactive_rules << "global_#{action}_#{resource}" if action =~ /^(read|destroy|pull)/
      end
    end
    @team_unactive_rules += %w[setting_repo global_setting_repo]

    @team_unactive_rules += %w[read_pull_request global_read_pull_request close_pull_request global_close_pull_request]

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
        if [ :add_member, :manage_group, :create_group ].exclude?(action)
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
        if show || resource == :team || (RULES[:admin_function][:resources].keys.exclude?(resource) && action == :read) || (action == :global_read && [ :member, :statistic ].include?(resource))
          validate(resource, rule)
        elsif RULES[:general_function][:resources].keys.include?(resource)
          validate(resource, rule) && validate(resource, rules[:read])
        else
          validate(resource, rule) && global_admin_team?
        end
      end
    end
  end

  alias_method :read_pull_request?, :read_repo?
  alias_method :create_pull_request?, :pull_repo?
  alias_method :modify_pull_request?, :setting_repo?
  alias_method :close_pull_request?, :setting_repo?

  alias_method :global_read_pull_request?, :global_read_repo?
  alias_method :global_create_pull_request?, :global_pull_repo?
  alias_method :global_modify_pull_request?, :global_setting_repo?
  alias_method :global_close_pull_request?, :global_setting_repo?

  def validate(resource, rule_value)
    return false if rule_value == 0
    self.read_attribute("#{resource}_rule") & rule_value == rule_value
  end

  def rules_hash
    TeamRole.rules_hash(self)
  end

  def can_enter_repos_bulk_mode
    (self.repo_rule & TeamRole.resource_rules[:repo].slice(:destroy, :global_destroy,
      :setting, :global_setting, :global_open_source, :global_read_internal_source).values.sum) > 0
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
    attrs = {}
    if rules_hash['general_function'].present?
      build_general_params(rules_hash['general_function']['resources'], attrs)
    end

    if rules_hash['resident_function'].present?
      build_resident_params(rules_hash['resident_function']['resources'], attrs)
    end

    if rules_hash['admin_function'].present?
      admin_team = rules_hash['admin_function'].delete('checked')
      attrs['team_rule'] = self.read_attribute(:team_rule)
      if admin_team
        attrs['team_rule'] = attrs['team_rule'] | RULES[:hide_function][:resources][:team][:rules][:admin][:value]
      else
        attrs['team_rule'] = attrs['team_rule'] & ~RULES[:hide_function][:resources][:team][:rules][:admin][:value]
      end
      build_admin_params(rules_hash['admin_function']['resources'], attrs)
    end

    update(attrs)
  end

  def build_general_params(resources, attrs)
    resources.each do |resource_data|
      resource = resource_data['key']
      attrs["#{resource}_rule"] ||= self.read_attribute("#{resource}_rule")

      if resource_data['general'].present?
        resource_data['general']['rules'].each do |action_data|
          action = action_data['key']
          if action_data['checked']
            attrs["#{resource}_rule"] = attrs["#{resource}_rule"] | RULES[:general_function][:resources][resource.to_sym][:general][:rules][action.to_sym][:value]
          else
            attrs["#{resource}_rule"] = attrs["#{resource}_rule"] & ~RULES[:general_function][:resources][resource.to_sym][:general][:rules][action.to_sym][:value]
          end
        end
      end

      if resource_data['global'].present?
        resource_data['global']['rules'].each do |action_data|
          action = action_data['key']
          if action_data['checked']
            attrs["#{resource}_rule"] = attrs["#{resource}_rule"] | RULES[:general_function][:resources][resource.to_sym][:global][:rules][action.to_sym][:value]
          else
            attrs["#{resource}_rule"] = attrs["#{resource}_rule"] & ~RULES[:general_function][:resources][resource.to_sym][:global][:rules][action.to_sym][:value]
          end
        end
      end
    end
    attrs
  end

  def build_resident_params(resources, attrs)
    resources.each do |resource_data|
      resource = resource_data['key']
      attrs["#{resource}_rule"] ||= self.read_attribute("#{resource}_rule")

      resource_data['rules'].each do |action_data|
        action = action_data['key']
        if action_data['checked']
          attrs["#{resource}_rule"] = attrs["#{resource}_rule"] | RULES[:resident_function][:resources][resource.to_sym][:rules][action.to_sym][:value]
        else
          attrs["#{resource}_rule"] = attrs["#{resource}_rule"] & ~RULES[:resident_function][:resources][resource.to_sym][:rules][action.to_sym][:value]
        end
      end
    end
    attrs
  end

  def build_admin_params(resources, attrs)
    resources.each do |resource_data|
      resource = resource_data['key']
      attrs["#{resource}_rule"] ||= self.read_attribute("#{resource}_rule")
      resource_data['rules'].each do |action_data|
        action = action_data['key']
        if action_data['checked']
          attrs["#{resource}_rule"] = attrs["#{resource}_rule"] | RULES[:admin_function][:resources][resource.to_sym][:rules][action.to_sym][:value]
        else
          attrs["#{resource}_rule"] = attrs["#{resource}_rule"] & ~RULES[:admin_function][:resources][resource.to_sym][:rules][action.to_sym][:value]
        end
      end
    end
    attrs
  end

  def can_add_to_team?(target_role)
    if self.system_default && target_role.system_default
      case ident
      when TeamRole::HUMAN_RESOURCES
        [ TeamRole::VIEWER, TeamRole::MEMBER, TeamRole::OUTSOURCED_MEMBER ].include?(target_role.ident)
      when TeamRole::ADMIN
        [ TeamRole::VIEWER, TeamRole::MEMBER, TeamRole::OUTSOURCED_MEMBER, TeamRole::HUMAN_RESOURCES ].include?(target_role.ident)
      when TeamRole::SUPER_ADMIN
        [ TeamRole::VIEWER, TeamRole::MEMBER, TeamRole::OUTSOURCED_MEMBER, TeamRole::HUMAN_RESOURCES, TeamRole::ADMIN ].include?(target_role.ident)
      when TeamRole::TEAM_OWNER
        true
      else
        false
      end
    else
      true
    end
  end

  def create_team_log
    action = if transaction_include_any_action?([ :destroy ])
      TeamLog::DELETE
             elsif transaction_include_any_action?([ :create ])
      TeamLog::CREATE
             end

    return if action.blank?
    log_title = self.name[0, TeamLog::MAX_LENGTH]

    TeamLog.add_log(
      self.operator,
      self,
      team,
      action,
      log_title # title
    )
  end

  def edu_ident
    'edu_' + ident
  end

  def i18n_name
    to_text || name
  end
end
