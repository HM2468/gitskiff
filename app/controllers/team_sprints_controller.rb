# frozen_string_literal: true

class TeamSprintsController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'sprints' }

  def index
    @sub = params[:sub].presence || 'active'
  end
end
