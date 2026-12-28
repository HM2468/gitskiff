# frozen_string_literal: true

# Three states nothing ever wrote, each kept alive by its column default or a
# constant alone:
#
#   - check_runs.status 'waiting' — a run is queued, then running, then
#     completed (docs/design/cicd_design.md, "State only moves forward"); the
#     trigger creates it queued and the callbacks move it forward.
#   - cicd_integration_events.state 'received' — the outbound trigger creates
#     a row 'processing' and the inbound callback lands as processed /
#     ignored / failed; the column's default was the only writer.
#   - pr_reviews.state 'draft' — a review is created submitted (the pending
#     inline comments it was reserved for were never built); the column's
#     default was the only writer.
#
# The two defaults go with the states, so a row can no longer be born in a
# state its model rejects. No row is in any of the three (nothing writes
# them): the rebuilt constraints would refuse to be created otherwise.
class RemoveDeadStates < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :check_runs, name: 'ck_check_runs_status'
    add_check_constraint :check_runs, "status IN ('queued', 'in_progress', 'completed')", name: 'ck_check_runs_status'

    change_column_default :cicd_integration_events, :state, from: 'received', to: nil
    remove_check_constraint :cicd_integration_events, name: 'ck_cicd_integration_events_state'
    add_check_constraint :cicd_integration_events, "state IN ('processing', 'processed', 'ignored', 'failed')",
                         name: 'ck_cicd_integration_events_state'

    change_column_default :pr_reviews, :state, from: 'draft', to: nil
  end

  def down
    change_column_default :pr_reviews, :state, from: nil, to: 'draft'

    remove_check_constraint :cicd_integration_events, name: 'ck_cicd_integration_events_state'
    add_check_constraint :cicd_integration_events, "state IN ('received', 'processing', 'processed', 'ignored', 'failed')",
                         name: 'ck_cicd_integration_events_state'
    change_column_default :cicd_integration_events, :state, from: nil, to: 'received'

    remove_check_constraint :check_runs, name: 'ck_check_runs_status'
    add_check_constraint :check_runs, "status IN ('queued', 'waiting', 'in_progress', 'completed')", name: 'ck_check_runs_status'
  end
end
