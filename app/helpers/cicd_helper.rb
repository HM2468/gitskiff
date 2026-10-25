# frozen_string_literal: true

module CicdHelper
  def cicd_initial_binding_configuration_json(binding)
    JSON.pretty_generate(
      'binding_key' => binding.fetch('binding_key', ''),
      'external_project_id' => binding.fetch('external_project_id', '')
    )
  end

  def cicd_integration_configuration_json(integration)
    # Secrets are write-only in the editor; blank values preserve stored ciphertext.
    JSON.pretty_generate(
      'base_url' => integration.base_url || 'http://jenkins:8080',
      'username' => integration.settings.fetch('username', ''),
      'api_token_secret' => '',
      'webhook_secret' => ''
    )
  end

  def cicd_pagination(collection, param_name: :page)
    options = params.permit(:q, :repo_page, :page, :sha, :ref, :status, :steps_page, :reports_page,
      :artifacts_page, :findings_page, :tests_page, :metrics_page).to_h
    render 'shared/pagination', collection:, options:, param_name:, inline: true
  end

  def cicd_enabled_for_repo?(repo)
    @cicd_repo_capabilities ||= {}
    @cicd_repo_capabilities[repo.id] = Cicd::RepositoryAccess.enabled?(repo) unless @cicd_repo_capabilities.key?(repo.id)
    @cicd_repo_capabilities[repo.id]
  end

  def cicd_external_link(label, value)
    url = Cicd::HttpUrl.safe(value)
    url ? link_to(label, url, class: 'text-sky-700 hover:underline', target: '_blank', rel: 'noopener noreferrer') : nil
  end

  def cicd_state(value)
    t("cicd.states.#{value}", default: value.to_s.humanize)
  end

  def cicd_enabled_label(value)
    value ? t('cicd.enabled') : t('cicd.disabled')
  end
end
