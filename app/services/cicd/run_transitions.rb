# frozen_string_literal: true

module Cicd
  # The only place check run states change (docs/cicd_design.md 6). Locks a
  # main run and its child checks in id order, moves them forward only, and
  # revokes the callback token once the main run is terminal.
  module RunTransitions
    module_function

    # The system ends a main run and its unfinished checks, e.g. superseded
    # by a newer commit (cancelled) or never delivered (error). reason is one
    # of Checks::Schema::REASONS. Finished runs keep their result.
    def finish!(main, conclusion, reason:)
      ActiveRecord::Base.transaction do
        runs = Checks::Run.where(id: main.id).or(Checks::Run.where(parent_run_id: main.id)).order(:id).lock.to_a
        now = Time.current
        runs.each do |run|
          run.revoke_callback_token if run.id == main.id
          if run.status != 'completed'
            run.assign_attributes(status: 'completed', conclusion:, completed_at: now)
            run.reason = reason
          end
          run.save! if run.changed?
        end
      end
      main.reload
    end
  end
end
