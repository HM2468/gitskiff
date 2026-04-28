module PunditCan
  extend ActiveSupport::Concern

  def can?(object, action, subject)
    return false if subject.blank? && !%w[create_group create_team].include?(action.to_s)

    pundit = Pundit.policy(object, subject)
    return pundit.send("#{action}?") unless Gitskiff::SafeRequestStore.active?

    cache_key = "#{pundit.object_id}:#{action}?"
    Gitskiff::SafeRequestStore.store[pundit.class.name] ||= {}
    Gitskiff::SafeRequestStore.store[pundit.class.name][cache_key] ||= pundit.send("#{action}?")
  rescue NoMethodError => e
    raise e.class, "无效的权限. #{object.class.name} action: #{action} #{subject.class.name}", e.backtrace
  end

  def can!(object, action, subject)
    pundit = Pundit.policy(object, subject)
    return pundit.send("#{action}!") if pundit.respond_to?("#{action}!")

    raise "无效的权限. #{object.class.name} action: #{action} #{subject.class.name}"
  end

  def can_with_reason?(object, action, subject, &block)
    can!(object, action, subject)
  rescue => ex
    block.call("Permission authentication failed!, #{ex.message}") if block_given?
    false
  end
end
