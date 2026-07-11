# frozen_string_literal: true

class HomeController < ApplicationController
  def index
    redirect_to dashboard_path_for if user_signed_in?
  end

  def error_400
    render layout: 'error', status: 400
  end

  def error_401
    render layout: 'error', status: 401
  end

  def error_403
    render layout: 'error', status: 403
  end

  def error_404
    render layout: 'error', status: 404
  end

  def error_500
    render layout: 'error', status: 500
  end

end
