# frozen_string_literal: true

class TeamKnowledgeBasesController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'knowledge_base' }

  def index
    @sub = params[:sub].presence || 'all'
    @knowledge_base_repo = @team.knowledge_base
  end
end
