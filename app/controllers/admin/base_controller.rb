# frozen_string_literal: true

module Admin
  class BaseController < ApplicationController
    before_action :login_required
    before_action :require_super_admin

    layout 'admin'

    private

    def require_super_admin
      render_404 unless current_user&.super_admin?
    end
  end
end
