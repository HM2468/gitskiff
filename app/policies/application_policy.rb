# frozen_string_literal: true

class ApplicationPolicy
  include PolicyHooks::PerInterruptHook
  per_interrupt :user_block?, false
  per_interrupt :is_admin!, true

  class Pundit::OutOfTeam < StandardError; end
  class Pundit::UnActiveTeamError < StandardError; end
  class Pundit::UnActiveMemberError < StandardError; end
  class Pundit::NotWhitelistIpError < StandardError; end
  class Pundit::UserBlockedError < StandardError; end
  class Pundit::InterceptorError < StandardError; end

  # repo pundit error
  class Pundit::RepoMembersOverFlow < StandardError; end
  class Pundit::ModifyPrivateForkPublicProperty < StandardError; end
  class Pundit::ModifyEntForkRepoPublicProperty < StandardError; end

  def self.inherited(child)
    child.instance_variable_set(:@per_interrupt_rules, @per_interrupt_rules.dup) if @per_interrupt_rules.present?
    child.instance_variable_set(:@per_methods, @per_methods.dup) if @per_methods.present?
    super
  end

  def self.new(user, record)
    return super unless Gitskiff::SafeRequestStore.active?

    Gitskiff::SafeRequestStore.store[self.name] ||= {}
    user_attrs = user.try(:initialize_attributes) || user
    record_attrs = record.try(:initialize_attributes) || record
    key = [ user_attrs, record_attrs ]
    Gitskiff::SafeRequestStore.store[self.name][key] ||= super
  end

  def initialize(user, record)
    @user = user
    @record = record
  end

  def index!
    false
  end

  def show!
    false
  end

  def create!
    false
  end

  def new!
    create!
  end

  def update!
    false
  end

  def edit!
    update!
  end

  def destroy!
    false
  end

  def create_team!
    true
  end

  def method_missing(method_name, *args)
    if method_name.to_s.end_with?('?')
      force_method = method_name.to_s.sub(/\?$/, '!')
      begin
        !!self.send(force_method)
      rescue Pundit::OutOfTeam, Pundit::NotDefinedError, Pundit::NotAuthorizedError, Pundit::UnActiveMemberError, Pundit::UnActiveTeamError, Pundit::Error, Pundit::UserBlockedError, Pundit::ModifyEntForkRepoPublicProperty, Pundit::ModifyPrivateForkPublicProperty, Pundit::RepoMembersOverFlow
        false
      rescue => ex
        Gitskiff::PoliciesLogger.info "###application_policy_method_missing_rescue: #{ex.message}, caller: #{caller[0..8]}"
        false
      end
    else
      super(method_name, args)
    end
  end

  def respond_to?(method_name)
    if method_name.to_s.end_with?('?')
      force_method = method_name.to_s.sub(/\?$/, '!')
      super(force_method)
    else
      super(method_name)
    end
  end

  private

  def user_block?
    if @user.present? && @user.blocked_user?
      raise Pundit::UserBlockedError.new('This user has been blocked or deactivated')
    else
      true
    end
  end

  def is_admin!
    return false unless ENV['INTERNAL_RAILS']

    @user.present? && @user.super_admin?
  end

  def public_repo_guest!
    @repo.try(:visibility_public?) && !(@team ? @team.has_member?(@user) :
      @user.get_access(@repo) >= UsersRepo::REPORTER)
  end

  class Scope
    attr_reader :user, :scope

    def initialize(user, scope)
      @user = user
      @scope = scope
    end

    def resolve
      scope.all
    end
  end
end
