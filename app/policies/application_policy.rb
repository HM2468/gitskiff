# frozen_string_literal: true

class ApplicationPolicy
  class Pundit::OutOfTeam < StandardError; end
  class Pundit::UnActiveTeamError < StandardError; end
  class Pundit::UnActiveMemberError < StandardError; end

  class Pundit::UserBlockedError < StandardError; end
  class Pundit::InterceptorError < StandardError; end

  # repo pundit error
  class Pundit::RepoMembersOverFlow < StandardError; end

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
    Team.creatable_by?(@user)
  end

  # The entry point of every permission check: `policy.action?` (method_missing
  # below, through PunditCan#can?) and PunditCan#can!. It runs the guards, then
  # the policy's bang method. A bang method that delegates to another policy's
  # bang method stays behind the guard of this outer call.
  #   - a blocked user is denied everything
  #   - write actions on an archived repo, its tickets, pull requests and so
  #     on are refused (Interceptors::RepoArchiveService)
  def call_checked(action)
    if @user.present? && @user.blocked?
      raise Pundit::UserBlockedError.new('This user has been blocked or deactivated')
    end
    Interceptors::RepoArchiveService.new(@record, action).intercept!

    public_send(action)
  end

  # `action?` answers `action!` through #call_checked, turning denials and
  # errors into false. Arguments are not passed on: the bang methods take
  # their own defaults.
  def method_missing(method_name, *args)
    if method_name.to_s.end_with?('?')
      force_method = method_name.to_s.sub(/\?$/, '!')
      begin
        !!call_checked(force_method)
      rescue Pundit::OutOfTeam, Pundit::NotDefinedError, Pundit::NotAuthorizedError, Pundit::UnActiveMemberError, Pundit::UnActiveTeamError, Pundit::Error, Pundit::UserBlockedError, Pundit::RepoMembersOverFlow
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
