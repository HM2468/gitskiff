class NamespacePolicy < ApplicationPolicy
  attr_reader :user, :namespace

  def initialize(user, namespace)
    @user = user
    @namespace = namespace
  end


  def create_repo?
    case @namespace.type
    when 'Team'
      team = Team.find_by_id(@namespace.id)
      TeamPolicy.new(@user, team).create_repo?
    else
      @namespace.owner_id == @user.id
    end
  end

  def create_repo!
    create_repo?
  end

  def method_missing(method_name, *args)
    case @namespace.type
    when 'Team'
      team = Team.find_by_id(@namespace.id)
      TeamPolicy.new(@user, team).send(method_name)
    else
      Gitskiff::PoliciesLogger.info "Pundit Error: wrong NamespacePolicy #{method_name} was called.. caller: #{caller[0..5]}"
      false
    end
  end

  def respond_to?(method_name)
    if method_name.to_s =~ /\?|!$/
      force_method = method_name.to_s.sub(/\?$/, '!')
      TeamPolicy.public_instance_methods.grep(/\w!$/).include?(force_method.to_sym)
    else
      false
    end
  end
end
