module NullableTeam
  extend ActiveSupport::Concern

  included do
    # Override the AR-generated belongs_to reader so that team_id=0 (system/unowned)
    # returns NullTeam::INSTANCE instead of nil, preventing NoMethodError at call sites.
    def team
      team_id.to_i == 0 ? NullTeam::INSTANCE : super
    end
  end
end
