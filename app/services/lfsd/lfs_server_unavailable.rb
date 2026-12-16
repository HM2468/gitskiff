# frozen_string_literal: true

module Lfsd
  # lfsd is unreachable, answered a non-2xx status or sent something that
  # is not the JSON it promised.
  class LfsServerUnavailable < StandardError; end
end
