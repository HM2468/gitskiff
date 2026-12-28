# frozen_string_literal: true

module Cicd
  # The check_run.requested body (docs/design/cicd_design.md 7.2). The callback token
  # is the only credential it carries; clone credentials stay in the CI.
  class TriggerPayload
    EVENT = 'check_run.requested'

    def initialize(main, delivery_id:, sent_at: Time.current)
      @main, @delivery_id, @sent_at = main, delivery_id, sent_at
    end

    def self.callback_url(main) = "#{Settings.gitskiff.url}/api/v1/hooks/cicd/runs/#{main.id}"

    def as_json(*)
      job = @main.integration_repo
      repo = @main.repo
      {
        'event' => EVENT, 'delivery_id' => @delivery_id, 'sent_at' => @sent_at.utc.iso8601,
        'run' => { 'id' => @main.id, 'job' => job.binding_key, 'attempt' => @main.attempt,
                   'checks' => Array(@main.requested_checks), 'callback_url' => self.class.callback_url(@main),
                   'callback_token' => @main.callback_token, 'timeout_minutes' => job.timeout_minutes },
        'repo' => { 'id' => repo.id, 'path_with_namespace' => repo.path_with_namespace, 'clone_url' => repo.http_url_to_repo,
                    'ssh_url' => repo.ssh_url_to_repo, 'web_url' => repo.web_url },
        'trigger' => { 'kind' => @main.trigger_event, 'reason' => @main.trigger_reason, 'sender' => sender },
        'head_sha' => @main.head_sha, 'ref' => @main.ref,
        'pull_request' => pull_request,
        'params' => job.job_params || {}
      }
    end

    def to_json(*) = JSON.generate(as_json)

    private

    def sender
      user = @main.triggered_by
      user && { 'id' => user.id, 'username' => user.username }
    end

    def pull_request
      pr = @main.pull_request or return
      { 'iid' => pr.iid, 'title' => pr.title, 'source_branch' => pr.source_branch, 'target_branch' => pr.target_branch,
        'base_sha' => @main.base_sha, 'web_url' => "#{@main.repo.web_url}/pull/#{pr.iid}" }
    end
  end
end
