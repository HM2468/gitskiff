# frozen_string_literal: true

module Cicd
  # The only place check run states change (docs/design/cicd_design.md 6). Locks a
  # main run and then its child checks in id order, moves them forward only
  # (queued → in_progress → completed; completed never changes again), and
  # revokes the callback token once the main run is terminal. Every change is
  # followed, after commit, by one Turbo refresh of the pages showing the run.
  module RunTransitions
    # Frames that reload on a cicd_refresh stream action
    REFRESH_TARGETS = '[data-cicd-refresh-src]'

    module_function

    # Applies one validated callback (Cicd::CallbackPayload). Returns
    # { run: result, checks: { key => result } } with results "applied",
    # "ignored" (duplicate, backward or already terminal) and "created"
    # (a check the trigger did not request), or nil when the main run became
    # terminal before the lock was taken.
    def apply_callback!(main, payload)
      results = nil
      changed = false
      ActiveRecord::Base.transaction do
        main, children = lock_family(main)
        next unless main.callback_token_digest

        now = Time.current
        job = main.integration_repo
        by_name = children.index_by(&:check_key)
        checks = payload.checks.to_h do |key, update|
          name = job.full_check_name(key)
          run = by_name[name]
          if run
            [ key, advance(run, update, now) ? 'applied' : 'ignored' ]
          elsif by_name.size < Cicd::Schema::MAX_CHECKS
            by_name[name] = create_check!(main, job, key, now)
            advance(by_name[name], update, now)
            [ key, 'created' ]
          else
            [ key, 'ignored' ]
          end
        end

        main_result = advance(main, payload.main, now) ? 'applied' : 'ignored'
        changed = main_result == 'applied' || checks.values.any? { |result| result != 'ignored' }
        if main.status == CheckLifecycle::QUEUED && by_name.each_value.any? { |run| run.status != CheckLifecycle::QUEUED }
          main.update!(status: CheckLifecycle::IN_PROGRESS, started_at: now)
          changed = true
        end
        close_unreported!(main, by_name.values, now) if main.status == CheckLifecycle::COMPLETED
        main.last_callback_at = now
        main.save!
        results = { run: main_result, checks: }
      end
      broadcast(main) if changed
      results
    end

    # The system ends a main run and its unfinished checks, e.g. superseded
    # by a newer commit (cancelled), never delivered (error) or silent
    # (timed_out). reason is one of Checks::Schema::REASONS. Finished runs
    # keep their result.
    def finish!(main, conclusion, reason:)
      ActiveRecord::Base.transaction do
        main, children = lock_family(main)
        now = Time.current
        [ main, *children ].each do |run|
          next if run.status == CheckLifecycle::COMPLETED

          run.assign_attributes(status: CheckLifecycle::COMPLETED, conclusion:, completed_at: now)
          run.reason = reason
          run.save!
        end
        revoke!(main)
      end
      broadcast(main)
      main
    end

    # Ends a main run the CI never reported as completed once all its checks
    # are: success when every check passed, failure otherwise
    def complete!(main)
      ActiveRecord::Base.transaction do
        main, children = lock_family(main)
        next if main.status == CheckLifecycle::COMPLETED || children.any? { |run| run.status != CheckLifecycle::COMPLETED }

        main.assign_attributes(status: CheckLifecycle::COMPLETED, completed_at: Time.current,
                               conclusion: children.all?(&:passed?) ? 'success' : 'failure')
        main.reason = 'not_reported'
        main.save!
        revoke!(main)
      end
      broadcast(main)
      main
    end

    # Pages showing the run reload their result frames, each with the
    # viewer's own session, so nothing user-specific is broadcast
    # (docs/design/cicd_design.md 9.4): the cicd_refresh stream action carries no
    # markup, only which frames reload (app/javascript/application.js)
    def broadcast(main)
      streams = [ [ main.repo, :checks ] ]
      streams.unshift([ main.pull_request, :checks ]) if main.pull_request_id
      ActiveRecord.after_all_transactions_commit do
        streams.each do |stream|
          Turbo::StreamsChannel.broadcast_action_later_to(stream, action: :cicd_refresh, targets: REFRESH_TARGETS)
        end
      end
    end

    def lock_family(main)
      locked = Checks::Run.lock.find(main.id)
      [ locked, locked.child_runs.order(:id).lock.to_a ]
    end

    # One run, one update: metadata while unfinished, then forward only
    def advance(run, update, now)
      return false if update.nil? || run.status == CheckLifecycle::COMPLETED

      run.details_url = update.details_url if update.details_url
      run.summary = update.summary if update.summary
      run.external_id = update.external_id if update.external_id
      case update.status
      when CheckLifecycle::IN_PROGRESS
        run.status = CheckLifecycle::IN_PROGRESS if run.status != CheckLifecycle::IN_PROGRESS
        run.started_at ||= now
      when CheckLifecycle::COMPLETED
        run.assign_attributes(status: CheckLifecycle::COMPLETED, conclusion: update.conclusion, completed_at: now)
        run.started_at ||= now
      end
      return false unless run.changed?

      run.save!
      true
    end

    # Checks still open when the pipeline finished were never reported: they
    # do not pass (docs/design/cicd_design.md 6.2)
    def close_unreported!(main, children, now)
      children.each do |run|
        next if run.status == CheckLifecycle::COMPLETED

        run.assign_attributes(status: CheckLifecycle::COMPLETED, conclusion: 'cancelled', completed_at: now)
        run.reason = 'not_reported'
        run.save!
      end
      main.revoke_callback_token
    end

    def revoke!(main)
      main.revoke_callback_token
      main.save! if main.changed?
    end

    # A check the CI reports although this trigger did not request it; shown,
    # but never a required check (only declared checks can be)
    def create_check!(main, job, key, now)
      name = job.full_check_name(key)
      attempt = Checks::Run.child_checks.where(repo_id: main.repo_id, head_sha: main.head_sha, check_key: name).maximum(:attempt).to_i + 1
      Checks::Run.create!(repo_id: main.repo_id, integration_id: main.integration_id, integration_repo: job,
                          pull_request_id: main.pull_request_id, triggered_by_id: main.triggered_by_id,
                          source_key: main.source_key, head_sha: main.head_sha, base_sha: main.base_sha, ref: main.ref,
                          execution_created_at: now, parent_run: main, check_key: name, name: job.check_label(key),
                          kind: 'check', status: CheckLifecycle::QUEUED, attempt:, idempotency_key: "#{main.idempotency_key}:check:#{key}")
    end

    private_class_method :lock_family, :advance, :close_unreported!, :revoke!, :create_check!
  end
end
