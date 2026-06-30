# frozen_string_literal: true

module Dispatcher
  def self.deliver(delivery)
    Router.deliver!(delivery)
  end
end
