# frozen_string_literal: true

# The partial index idx_cicd_event_retry (state = 'failed', next_retry_at)
# served IntegrationEvent.retryable, a scope with no caller: a failed
# trigger is retried by Cicd::DispatchJob rescheduling itself with backoff,
# never by a scan for the events whose next attempt is due. next_retry_at
# itself stays — the dispatch writes it when it schedules the next attempt
# and the integration page's delivery log shows when that is.
class DropCicdEventRetryIndex < ActiveRecord::Migration[8.1]
  def up
    remove_index :cicd_integration_events, name: 'idx_cicd_event_retry'
  end

  def down
    add_index :cicd_integration_events, [ :state, :next_retry_at ], where: "state = 'failed'", name: 'idx_cicd_event_retry'
  end
end
