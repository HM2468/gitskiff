# frozen_string_literal: true

# A team may run several active sprints at the same time: drop the partial
# unique index that allowed only one sprint with status 'active' per team.
class DropSprintsOneActivePerTeamIndex < ActiveRecord::Migration[8.1]
  def up
    remove_index :sprints, name: :index_sprints_one_active_per_team
  end

  def down
    add_index :sprints, :team_id, name: :index_sprints_one_active_per_team,
                                unique: true, where: "(status::text = 'active'::text)"
  end
end
