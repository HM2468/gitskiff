# frozen_string_literal: true

class UsersController < ApplicationController
  before_action :authenticate_user!
  before_action :find_user

  def show
    redirect_to personal_home_path(namespace: @user.username)
  end

  private

  def find_user
    @user = User.find_by!(username: params[:namespace])
  rescue ActiveRecord::RecordNotFound
    render template: 'home/error_404', status: :not_found, layout: 'error'
  end
end
