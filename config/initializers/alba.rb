# frozen_string_literal: true

# ActiveSupport JSON encoding so Resource#serialize renders times as ISO 8601
# (the stdlib JSON backend would call Time#to_s)
Alba.backend = :active_support
