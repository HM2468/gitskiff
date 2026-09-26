# frozen_string_literal: true

module ApplicationCable
  # Cable connections reuse the Devise/Warden session cookie; anonymous
  # sockets are rejected so only signed-in users can subscribe to streams.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = env['warden']&.user(:user) || reject_unauthorized_connection
    end
  end
end
