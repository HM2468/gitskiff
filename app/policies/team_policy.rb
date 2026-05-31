# frozen_string_literal: true

class TeamPolicy < ApplicationPolicy
  include TeamRoleRule
  per_interrupt :is_admin!, true, except: [ :remove_team!, :push_repo! ]

  attr_reader :user, :team

  def initialize(user, team)
    @user = user
    @team = team
  end

  def member!
    @user.in_the_team?(@team)
  end

  # ---------------------------------------------------------------------------
  # Repo
  # ---------------------------------------------------------------------------

  def read_repo!(visible = 'private', &block)
    read_rules(:read, :repo, visible, block)
  end

  def create_repo!(visible = 'private', &block)
    write_rules(:create, :repo, visible, block)
  end

  def setting_repo!(visible = 'private', &block)
    write_rules(:setting, :repo, visible, block)
  end

  def destroy_repo!
    whitelist_ip!
    member_active!
    return true if member_role && member_role.global_destroy_repo?
    return false unless member_role && member_role.destroy_repo?
    block_given? ? yield : false
  end

  def open_source_repo!
    whitelist_ip!
    member_active!
    member_role && member_role.global_open_source_repo?
  end

  def pull_repo!(visible = 'private')
    whitelist_ip!
    member_active! unless visible == 'public'
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    return true if member && member_role.global_pull_repo?
    return false unless member && member_role.pull_repo?
    block_given? ? yield : false
  end

  def push_repo!(visible = 'private')
    unless visible == 'public'
      team_active!
      whitelist_ip!
      member_active!
      return true if member && member_role.global_push_repo?
      return false unless member && member_role.push_repo?
    else
      return true if member && member_role.global_push_repo?
    end
    block_given? ? yield : false
  end

  def fork_repo!(visible = Repo::CLOSE_SOURCE)
    unless visible == 'public'
      whitelist_ip!
      member_active!
      team_active!
      return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
      return true if member && member_role.global_pull_repo?
      return false unless member && member_role.pull_repo?
    else
      return true if member && member_role.global_pull_repo?
    end
    block_given? ? yield : false
  end

  # ---------------------------------------------------------------------------
  # Pull Request
  # ---------------------------------------------------------------------------

  def read_pull_request!(visible = 'private', &block)
    read_rules(:read, :pull_request, visible, block)
  end

  def create_pull_request!(visible = 'private')
    team_active!
    whitelist_ip!
    member_active!
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    return true if member_role.try(:global_create_pull_request?)
    return false unless member_role.try(:create_pull_request?)
    block_given? ? yield : false
  end

  def modify_pull_request!(visible = 'private', &block)
    write_rules(:modify, :pull_request, visible, block)
  end

  # merge uses the repo's merge_pr bitmask, not pull_request's merge bitmask
  def merge_pull_request!(visible = 'private', &block)
    write_rules(:merge_pr, :repo, visible, block)
  end

  def close_pull_request!(visible = 'private', &block)
    write_rules(:close, :pull_request, visible, block)
  end

  # ---------------------------------------------------------------------------
  # Ticket
  # ---------------------------------------------------------------------------

  def read_ticket!(visible = 'private')
    whitelist_ip!
    member_active!
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    return true if member && member_role.global_read_ticket?
    return false unless member && member_role.read_ticket?
    block_given? ? yield : true
  end

  def create_ticket!(visible = 'private')
    team_active!
    whitelist_ip!
    member_active!
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    return true if member_role && member_role.global_create_ticket?
    return false unless member_role && member_role.create_ticket?
    block_given? ? yield : true
  end

  def modify_attr_ticket!(visible = 'private')
    unless visible == 'public'
      team_active!
      whitelist_ip!
      member_active!
      return true if member_role && member_role.global_modify_attr_ticket?
      return false unless member_role && member_role.modify_attr_ticket?
    else
      return true if member_role && member_role.global_modify_attr_ticket?
    end
    block_given? ? yield : false
  end

  def modify_main_ticket!(visible = 'private')
    unless visible == 'public'
      team_active!
      whitelist_ip!
      member_active!
      return true if member_role && member_role.global_modify_main_ticket?
      return false unless member_role && member_role.modify_main_ticket?
    else
      return true if member_role && member_role.global_modify_main_ticket?
    end
    block_given? ? yield : false
  end

  def destroy_ticket!(visible = 'private')
    if visible == 'public'
      return true if member && member_role.global_destroy_ticket?
    else
      whitelist_ip!
      member_active!
      return true if member && member_role.global_destroy_ticket?
      return false unless member && member_role.destroy_ticket?
    end
    block_given? ? yield : false
  end

  alias :update_ticket!      :modify_attr_ticket!
  alias :update_ticket_main! :modify_main_ticket!
  alias :write_ticket!       :create_ticket!

  # ---------------------------------------------------------------------------
  # Milestone
  # ---------------------------------------------------------------------------

  def read_milestone!(visible = nil)
    whitelist_ip!
    member_active! unless visible == 'public'
    return true if member_role && member_role.try(:global_admin_team?)
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    yield if block_given?
  end

  def create_milestone!(with_target = nil, &block)
    team_active!
    whitelist_ip!
    member_active!
    return true unless with_target
    return true if member && member_role.try(:global_admin_team?)
    block.call if block.is_a?(Proc)
  end

  def update_milestone!(with_target = nil, &block)
    team_active!
    whitelist_ip!
    member_active!
    return true if member && member_role.try(:global_admin_team?)
    block.call if block.is_a?(Proc)
  end

  def destroy_milestone!(with_target = nil, &block)
    whitelist_ip!
    member_active!
    return true if member && member_role.try(:global_admin_team?)
    block.call if block.is_a?(Proc)
  end

  # ---------------------------------------------------------------------------
  # Other explicit methods
  # ---------------------------------------------------------------------------

  def remove_team!
    team_owner?
  end

  def enter_repos_bulk_mode!
    member_role && member_role.can_enter_repos_bulk_mode
  end

  # @deprecated
  def access!
    return false if member_role.try(:ident) == TeamRole::VIEWER
    whitelist_ip!
    member_active!
    return false unless member_role.validate('access', 1)
    return true if member.present?
    false
  end

  # ---------------------------------------------------------------------------
  # Generated methods
  #
  # The methods below follow a pure bitmask pattern with no business-specific
  # branches. They are generated by .generate_policy_methods! (called at the
  # bottom of this class) to avoid repetitive boilerplate while keeping the
  # logic easy to follow in one place.
  #
  # Local (non-global) methods generated — all delegate to read_rules /
  # write_rules / destroy_rules:
  #
  #   read_doc!           create_doc!         update_doc!
  #   destroy_doc!        setting_doc!
  #   read_member!
  #   read_statistic!     read_access!
  #   read_event!
  #   read_ip_restrictions!  read_repo_ip_restrictions!  update_repo_ip_restrictions!
  #   read_log!           read_emergency_log! read_git_lfs!
  #   read_hook!          setting_hook!
  #   read_key!           setting_key!
  #   read_ticket_type_status!  setting_ticket_type_status!
  #   read_automation!    setting_automation!
  #   read_label_manage!  setting_label_manage!
  #   read_info!          setting_info!
  #   read_role!          setting_role!       export_role!
  #   read_emergency!     setting_emergency!
  #   read_security!      setting_security!
  #   read_notice!        create_notice!
  #   read_message!       create_message!
  #   add_member_member!  add_other_team_member_member!
  #   destroy_member!     setting_member!
  #   create_group_member! manage_group_member! change_role_member!
  #   admin_team!         merge_pr_repo!
  #
  # Global methods generated — all check team_active? + whitelist_ip? +
  # member_active? then delegate to the bitmask predicate:
  #
  #   global_read_doc!    global_create_doc!  global_update_doc!
  #   global_destroy_doc! global_setting_doc!
  #   global_read_member! global_read_statistic! global_read_access!
  #   global_read_event!  global_read_ip_restrictions! ...
  #   global_read_log!    global_read_emergency_log!  global_read_git_lfs!
  #   global_read_hook!   global_setting_hook! ...
  #   (all admin_function resources)
  #   global_admin_team!  global_merge_pr_repo!
  #   global_read_repo!   global_create_repo!  global_destroy_repo!
  #   global_setting_repo! global_pull_repo!   global_push_repo!
  #   global_open_source_repo! global_read_internal_source_repo!
  #   global_merge_pr_repo!
  #   global_read_ticket! global_create_ticket! ...
  #   global_read_pull_request! global_create_pull_request! ...
  # ---------------------------------------------------------------------------

  SKIP_GENERATE = %w[
    read_repo! create_repo! setting_repo! destroy_repo! open_source_repo!
    pull_repo! push_repo! fork_repo!
    read_pull_request! create_pull_request! modify_pull_request!
    merge_pull_request! close_pull_request!
    read_ticket! create_ticket! modify_attr_ticket! modify_main_ticket! destroy_ticket!
  ].freeze

  def self.generate_policy_methods!
    TeamRole.resource_rules.each do |resource, rules|
      rules.each_key do |action|
        method_name = "#{action}_#{resource}!"
        next if SKIP_GENERATE.include?(method_name)

        if action.to_s.start_with?('global_')
          define_method(method_name) do |&block|
            team_active! if TeamRole.team_unactive_rules.exclude?("#{action}_#{resource}")
            whitelist_ip!
            member_active!
            if member_role && member_role.send("#{action}_#{resource}?")
              return true
            end
            block.call if block.is_a?(Proc)
          end
        else
          define_method(method_name) do |visible = 'private', &block|
            case action
            when :read    then read_rules(action, resource, visible, block)
            when :destroy then destroy_rules(action, resource, block)
            else               write_rules(action, resource, visible, block)
            end
          end
        end
      end
    end
  end

  generate_policy_methods!

  protected

  def team_owner?
    user.present? && user == team.owner
  end

  def member
    return if team.blank? || user.blank?
    user.team_member(team)
  end

  def member_role
    member && member.team_role
  end

  def member_active!
    raise Pundit::OutOfTeam.new('User has not joined the team!') if member.blank?
    raise Pundit::UnActiveMemberError.new('You have been locked by the team administrator and cannot access team resources') unless member.active?
    true
  end

  def team_active!
    true
  end

  def whitelist_ip!
    return unless team
    raise Pundit::NotWhitelistIpError.new('team IP whitelist (or blacklist) verification failed.') unless team.verified_ip?(user)
  end

  # CUSTOMER role cannot access any team-level management area; they may only
  # access repository content via community pages. Raise OutOfTeam so callers
  # handle it the same way as non-members.
  def customer_restricted!
    return unless member_role&.ident == TeamRole::CUSTOMER
    raise Pundit::OutOfTeam.new('Customer role cannot access team pages')
  end

  # OUTSOURCED_MEMBER write operations must be scoped to resources the member
  # is directly involved in (author / assignee). Callers pass a block that
  # returns true when the resource belongs to this user; if no block is given
  # the check is skipped (read-only paths don't need it).
  def outsourced_scope_check!(&block)
    return unless member_role&.ident == TeamRole::OUTSOURCED_MEMBER
    raise Pundit::NotAuthorizedError.new('Outsourced member can only modify their own resources') unless block_given? && yield
  end

  def read_rules(action, resource, visible, block)
    whitelist_ip!
    member_active! unless visible == 'public'
    customer_restricted! unless visible == 'public'
    return true if visible == 'internal' && member_role && member_role.global_read_internal_source_repo?
    global_rule_value = member_role && member_role.send("global_#{action}_#{resource}?")
    return global_rule_value if TeamRole.admin_rules.include?("#{action}_#{resource}".to_sym) || global_rule_value
    if block.present? && block.is_a?(Proc)
      return false unless member_role && member_role.send("#{action}_#{resource}?")
      block.call
    else
      member_role && member_role.send("#{action}_#{resource}?")
    end
  end

  def write_rules(action, resource, visible, block)
    team_active! if TeamRole.team_unactive_rules.exclude?("#{action}_#{resource}")
    whitelist_ip!
    member_active!
    customer_restricted!
    global_rule_value = member_role && member_role.send("global_#{action}_#{resource}?")
    return global_rule_value if TeamRole.admin_rules.include?("#{action}_#{resource}".to_sym) || global_rule_value
    if block.is_a?(Proc)
      return false unless member_role && member_role.send("#{action}_#{resource}?")
      block.call
    else
      member_role && member_role.send("#{action}_#{resource}?")
    end
  end

  def destroy_rules(action, resource, block)
    whitelist_ip!
    member_active!
    customer_restricted!
    return true if resource.is_a?(Team) && resource.owner_id == @user.id
    global_rule_value = member_role && member_role.send("global_#{action}_#{resource}?")
    return global_rule_value if TeamRole.admin_rules.include?("#{action}_#{resource}".to_sym) || global_rule_value
    return false unless member_role && member_role.send("#{action}_#{resource}?")
    block.call if block.is_a?(Proc)
  end

  class Scope
    attr_reader :user, :team, :member_role
    include ScopeConcerns::WikiEntry
    include ScopeConcerns::Ticket
    include ScopeConcerns::Repo
    include ScopeConcerns::PullRequest
    include ScopeConcerns::Milestone
    include ScopeConcerns::Member
    include ScopeConcerns::TicketRecycleBin

    class ScopeError < StandardError; end

    def initialize(user, team)
      @user = user
      @team = team

      @member_role = if user.super_admin?
                       team.team_roles.find_by_ident('super_admin')
                     else
                       valid_member_role!
                       user.team_member(team).team_role
                     end
      raise ScopeError.new('Corresponding team role not found') unless member_role
    end

    protected

    def valid_member_role!
      raise ScopeError.new('team or user does not exist') unless user.present? && team.present?
      raise ScopeError.new('This user has been blocked or deactivated') if user.block?
      raise ScopeError.new('The user is not a member of the team or has been blocked by the team!') unless user.team_member(team).try(:active?)
      raise ScopeError.new('team IP whitelist (or blacklist) verification failed.') unless team.verified_ip?(user)
    end
  end
end
