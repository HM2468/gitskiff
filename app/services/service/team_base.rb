# frozen_string_literal: true

module Service
  # Base class for team-scoped service objects.
  #
  # Provides everything in Service::Base plus:
  #   - team accessor
  #   - Guard that raises ArgumentError if the team argument is not a Team instance
  #     (services including Tickets::PersonalRepoSupport also take NullTeam)
  #   - Standard constructor: (team, current_user = nil, params = {})
  class TeamBase < Base
    attr_reader :team

    def initialize(team, current_user = nil, params = {})
      unless team.is_a?(Team) || accepts_personal_repo?(team, params)
        raise ArgumentError, "expected a Team, got #{team.class}"
      end

      @team         = team
      @current_user = current_user
      @params       = params.dup
    end

    private

    def accepts_personal_repo?(_team, _params) = false
  end
end
