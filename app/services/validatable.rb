# frozen_string_literal: true

# Mixin that adds a declarative validation and authorization DSL to service objects.
#
# Usage:
#   class Repos::Branches::CreateService < Service::RepoBase
#     include Validatable
#
#     authorize :push_code, on: -> { repo }
#     validate  :branch_name_valid?
#     validate  :ref_exists?
#
#     def call
#       validate!
#       # ... business logic ...
#     end
#
#     private
#
#     def branch_name_valid?
#       raise Service::ValidationError, '...' unless Gitskiff::GitRefValidator.validate(@branch_name)
#     end
#   end
module Validatable
  extend ActiveSupport::Concern

  included do
    # Inheriting classes get their own copies so parent registrations are not polluted.
    class_attribute :_validations,    default: []
    class_attribute :_authorizations, default: []
  end

  class_methods do
    # Register a validation method name, called as an instance method during validate!.
    # The method should raise Service::ValidationError (or a subclass) on failure.
    def validate(method_name)
      self._validations = _validations + [ method_name ]
    end

    # Register a Pundit authorization check.
    # action:  the policy action symbol (e.g. :push_code)
    # on:      a lambda evaluated in instance context; must return the policy subject
    def authorize(action, on:)
      self._authorizations = _authorizations + [ { action:, subject_proc: on } ]
    end
  end

  # Run all registered authorization checks, then all registered validation methods.
  # Raises Service::AuthorizationError or Service::ValidationError on the first failure.
  def validate!
    _authorizations.each do |check|
      subject = instance_exec(&check[:subject_proc])
      raise Service::AuthorizationError unless can?(current_user, check[:action], subject)
    end

    _validations.each { |method_name| send(method_name) }
  end
end
