module PunditCan
  extend ActiveSupport::Concern

  GLOBAL_ACTIONS_WITHOUT_SUBJECT = %w[create_group create_team].freeze

  # Returns true/false. Uses request-scoped cache when available.
  def can?(object, action, subject)
    return false if subject.blank? && !GLOBAL_ACTIONS_WITHOUT_SUBJECT.include?(action.to_s)

    policy = Pundit.policy(object, subject)

    unless Gitskiff::SafeRequestStore.active?
      return policy.send(:"#{action}?")
    end

    cache = Gitskiff::SafeRequestStore.store[policy.class.name] ||= {}
    cache_key = "#{policy.object_id}:#{action}?"
    cache.key?(cache_key) ? cache[cache_key] : (cache[cache_key] = policy.send(:"#{action}?"))
  rescue NoMethodError => e
    raise e.class, permission_error_message(object, action, subject), e.backtrace
  end

  # Raises on denial. Prefers the bang method for richer error messages; it runs
  # behind the same guards as can? (ApplicationPolicy#call_checked).
  def can!(object, action, subject)
    policy = Pundit.policy(object, subject)
    bang   = :"#{action}!"
    return policy.call_checked(bang) if policy.respond_to?(bang)

    raise permission_error_message(object, action, subject)
  end

  # Calls the block with a reason string if permission is denied; returns false.
  def can_with_reason?(object, action, subject, &block)
    can!(object, action, subject)
  rescue => ex
    block&.call(ex.message)
    false
  end

  private

  def permission_error_message(object, action, subject)
    I18n.t('errors.invalid_permission',
      user:    object.class.name,
      action:  action.to_s,
      subject: subject.class.name)
  end
end
