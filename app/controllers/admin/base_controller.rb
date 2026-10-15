# frozen_string_literal: true

module Admin
  class BaseController < ApplicationController
    # The admin panel (User::ADMIN_PANELS key) a controller belongs to; its bit
    # in users.role is required. nil: the dashboard, open to every admin.
    class_attribute :admin_panel, instance_writer: false

    def self.panel(key)
      User::ADMIN_PANELS.fetch(key)
      self.admin_panel = key
    end

    before_action :login_required
    before_action :require_admin_panel

    layout 'admin'

    private

    def require_admin_panel
      allowed = admin_panel ? current_user&.admin_panel?(admin_panel) : current_user&.admin_role?
      render_404 unless allowed
    end
  end
end
