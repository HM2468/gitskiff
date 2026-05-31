# frozen_string_literal: true

module KnowledgeBases
  ValidationError = Class.new(StandardError)
  DocFileError    = Class.new(StandardError)

  class BaseService < Teams::BaseService
    attr_accessor :team, :current_user, :params

    def initialize(team, current_user, params = {})
      @team         = team
      @current_user = current_user
      @params       = params.is_a?(ActionController::Parameters) ? params.with_indifferent_access : params.dup
    end
  end
end
