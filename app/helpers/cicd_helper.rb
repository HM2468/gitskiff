# frozen_string_literal: true

module CicdHelper
  def cicd_integration_configuration_json(integration)
    # Secrets are write-only in the editor; blank values preserve stored ciphertext.
    JSON.pretty_generate(
      'base_url' => integration.base_url || 'http://jenkins:8080',
      'signing_secret' => '',
      'auth_token_secret' => ''
    )
  end

  def cicd_pagination(collection, param_name: :page)
    options = params.permit(:q, :repo_page, :page, :sha, :ref, :status).to_h
    render 'shared/pagination', collection:, options:, param_name:, inline: true
  end

  def cicd_enabled_for_repo?(repo)
    @cicd_repo_capabilities ||= {}
    @cicd_repo_capabilities[repo.id] = Cicd::RepositoryAccess.enabled?(repo) unless @cicd_repo_capabilities.key?(repo.id)
    @cicd_repo_capabilities[repo.id]
  end

  # A link the CI reported; nothing for anything but plain http(s)
  def cicd_external_link(label, value, extra_class: nil)
    url = Cicd::HttpUrl.link(value)
    return unless url

    link_to(url, class: [ 'inline-flex items-center gap-1 text-sky-700 hover:underline', extra_class ].compact.join(' '),
                 target: '_blank', rel: 'noopener noreferrer') do
      safe_join([ tag.span(label), remix_icon(:external_link) ])
    end
  end

  def cicd_state(value)
    t("cicd.states.#{value}", default: value.to_s.humanize)
  end

  # The run's state for display: its conclusion once completed
  def cicd_run_state(run) = cicd_state(run.status == 'completed' ? run.conclusion : run.status)

  CICD_STATE_ICONS = {
    'queued' => [ :time_line, 'text-gray-400' ], 'waiting' => [ :time_line, 'text-gray-400' ],
    'in_progress' => [ :check_running, 'text-amber-500 animate-spin' ],
    'success' => [ :check_circle, 'text-green-600' ], 'warning' => [ :error_warning, 'text-amber-500' ],
    'neutral' => [ :check_neutral, 'text-gray-500' ], 'skipped' => [ :check_neutral, 'text-gray-400' ],
    'cancelled' => [ :check_neutral, 'text-gray-500' ]
  }.freeze

  # nil run: the check has no result on this commit yet
  def cicd_state_icon(run)
    state = run ? (run.status == 'completed' ? run.conclusion : run.status) : 'queued'
    icon, color = CICD_STATE_ICONS.fetch(state, [ :error, 'text-red-600' ])
    remix_icon(icon, extra_class: "#{color} text-base flex-shrink-0", role: 'img', aria: { label: run ? cicd_run_state(run) : t('cicd.check_missing') })
  end

  # Why the system ended the run, when it did
  def cicd_reason(run)
    t("cicd.reasons.#{run.reason}") if run.reason.present?
  end

  # Wall-clock time of a finished or running run
  def cicd_duration(run)
    return unless run.started_at

    seconds = ((run.completed_at || Time.current) - run.started_at).to_i
    seconds < 60 ? t('cicd.duration.seconds', count: seconds) : t('cicd.duration.minutes', count: seconds / 60)
  end

  def cicd_enabled_label(value)
    value ? t('cicd.enabled') : t('cicd.disabled')
  end
end
