# frozen_string_literal: true

# Scope checks shared by the bearer tokens API v2 and git over HTTP accept
# (PersonalAccessToken, OauthAccessToken). Scopes are `resource:access`, see
# PersonalAccessToken::RESOURCES / ACCESS_LEVELS; a higher level implies every
# lower one (write => read).
#
# The including class implements #granted_scopes (Array of scope strings) and
# has a last_used_at column.
module ScopedToken
  extend ActiveSupport::Concern

  LAST_USED_THROTTLE = 1.minute

  class_methods do
    # { 'repo' => 'write', ... } from the UI matrix; 'none'/blank entries dropped
    def scopes_from_matrix(matrix)
      matrix.to_h.filter_map do |resource, access|
        "#{resource}:#{access}" if PersonalAccessToken::RESOURCES.include?(resource.to_s) && PersonalAccessToken::ACCESS_LEVELS.key?(access.to_s)
      end
    end
  end

  # Highest access level granted for a resource ('read' / 'write'), or nil
  def access_for(resource)
    levels = granted_scopes.filter_map do |scope|
      res, access = scope.to_s.split(':', 2)
      access if res == resource.to_s && PersonalAccessToken::ACCESS_LEVELS.key?(access)
    end
    levels.max_by { |access| PersonalAccessToken::ACCESS_LEVELS[access] }
  end

  def allows?(resource, access)
    granted = PersonalAccessToken::ACCESS_LEVELS[access_for(resource)]
    granted.present? && granted >= PersonalAccessToken::ACCESS_LEVELS.fetch(access.to_s)
  end

  # Throttled so a burst of API calls costs at most one write per minute
  def touch_last_used!
    return if last_used_at.present? && last_used_at > LAST_USED_THROTTLE.ago

    update_column(:last_used_at, Time.current)
  end
end
