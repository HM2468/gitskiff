class NamespacePolicy < ApplicationPolicy
  attr_reader :user, :namespace

  def initialize(user, namespace)
    @user = user
    @namespace = namespace
  end


  def method_missing(method_name, *args)
    # if 'Team' == @namespace.type
    #   team = Team.find_by_id(@namespace.id)
    #   TeamPolicy.new(@user, team).send(method_name)
    # else
    #   group = Group.find_by_id(@namespace.id)
    #   GroupPolicy.new(@user, group).send(method_name)
    # end
    case @namespace.type
    when 'Team'
      team = Team.find_by_id(@namespace.id)
      TeamPolicy.new(@user, team).send(method_name)
    else
      Gitskiff::PoliciesLogger.info "Pundit Error: wrong NamespacePolicy #{method_name} was called.. caller: #{caller[0..5]}" unless method_name =~ /create_repo/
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
