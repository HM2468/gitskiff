# frozen_string_literal: true

class PasswordsController < Devise::PasswordsController
  skip_before_action :verify_authenticity_token, only: [ :create, :update ]

  # GET /password/new  — forget password form
  def new
    super
  end

  # POST /password  — send reset instructions
  def create
    super
  end

  # GET /password/edit?reset_password_token=...
  def edit
    super
  end

  # PUT /password
  def update
    super
  end
end
