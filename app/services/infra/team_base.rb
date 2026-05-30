# frozen_string_literal: true

module Service
  # Base class for team-scoped service objects.
  #
  # Provides everything in Service::Base plus:
  #   - team accessor
  #   - Guard that raises ArgumentError if the team argument is not a Team instance
  #   - Standard constructor: (team, current_user = nil, params = {})
  class TeamBase < Base
    attr_reader :team

    def initialize(team, current_user = nil, params = {})
      raise ArgumentError, "expected a Team, got #{team.class}" unless team.is_a?(Team)

      @team         = team
      @current_user = current_user
      @params       = params.dup
    end
  end
end
