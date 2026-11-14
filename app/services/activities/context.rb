module Activities
  # Internal effects (commit commands, automatic comments) are still logged,
  # but do not count as another user operation.
  class Context < ActiveSupport::CurrentAttributes
    attribute :origin
  end
end
