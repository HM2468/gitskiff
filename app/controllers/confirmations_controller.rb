# frozen_string_literal: true

class ConfirmationsController < Devise::ConfirmationsController
  # GET /verification/new
  def new
    super
  end

  # POST /verification
  def create
    super
  end

  # GET /verification?confirmation_token=...
  def show
    super
  end
end
