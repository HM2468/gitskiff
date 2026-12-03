# frozen_string_literal: true

# Single source of truth for application configuration. Required from the end
# of config/application.rb (after the application class body), i.e. BEFORE
# config/environments/*.rb loads — environment files derive their host wiring
# (config.hosts, ActionCable origins, mailer URL options) from Settings
# instead of hardcoding hostnames.
#
# Loads config/<name>.yml (ERB, YAML aliases, Rails.env section) as nested
# ActiveSupport::OrderedOptions: values are reachable as methods
# (Settings.gitskiff.host) or by string / symbol key (Settings.gitskiff['host']).
# Missing keys return nil; use a bang method (Settings.gitskiff.host!) to raise.
module ConfigOptions
  module_function

  def load(name)
    wrap(Rails.application.config_for(name))
  end

  def wrap(value)
    case value
    when Hash  then ActiveSupport::OrderedOptions.new.update(value.to_h { |k, v| [ k.to_sym, wrap(v) ] })
    when Array then value.map { |v| wrap(v) }
    else value
    end
  end

  # Returns parent[key], creating an empty section when it is absent
  def section(parent, key)
    parent[key] ||= ActiveSupport::OrderedOptions.new
  end
end

Settings = ConfigOptions.load(:settings)

ConfigOptions.section(Settings, 'gitskiff')
Settings.gitskiff['max_request_duration_seconds'] ||= 117

# ---- External base URL — the only reader of the host ENV family ------------
# GITSKIFF_HOST + GITSKIFF_PROTOCOL are the sole inputs (the same pair the
# docker stack passes to Rails, git-gate, lfsd and mcp). No other file may
# read them, default a hostname, or re-derive these keys. GITSKIFF_HOST is a
# bare hostname with an optional ":port" suffix for non-standard ports.

raw_host = ENV.fetch('GITSKIFF_HOST', 'localhost').strip
raise ArgumentError, "GITSKIFF_HOST must be a bare hostname, optionally host:port (got: #{raw_host.inspect})" if raw_host.include?('://')

Settings.gitskiff['host'], explicit_port = raw_host.split(':', 2)
raise ArgumentError, "GITSKIFF_HOST port suffix must be numeric (got: #{raw_host.inspect})" if explicit_port && !explicit_port.match?(/\A\d+\z/)

Settings.gitskiff['protocol'] = protocol = ENV.fetch('GITSKIFF_PROTOCOL', 'http').strip.downcase
raise ArgumentError, "GITSKIFF_PROTOCOL must be 'http' or 'https' (got: #{ENV.fetch('GITSKIFF_PROTOCOL', '').inspect})" unless %w[http https].include?(protocol)

Settings.gitskiff['https'] = Settings.gitskiff['use_https'] = (protocol == 'https')
Settings.gitskiff['port'] = explicit_port ? explicit_port.to_i : (Settings.gitskiff.https ? 443 : 80)
Settings.gitskiff['non_standard_port'] = ![ 443, 80 ].include?(Settings.gitskiff.port.to_i)
Settings.gitskiff['host_with_protocol'] = "#{protocol}://#{Settings.gitskiff.host}" # eg: https://git.example.com
Settings.gitskiff['relative_url_root'] ||= ENV['RAILS_RELATIVE_URL_ROOT'] || ''
Settings.gitskiff['url'] = [ protocol, '://', Settings.gitskiff.host,
                              (":#{Settings.gitskiff.port}" if Settings.gitskiff.non_standard_port),
                              Settings.gitskiff.relative_url_root ].join

# Every host(:port) form this instance answers on, consumed by
# Gitskiff::UrlBlocker (internal_web?), Markdown::ExternalLinks and
# RepoPathNamespace::HOSTS_URL_PREFIX. The bare host covers the public vhost
# (nginx :80/:443); the portful local entries cover direct puma access.
dev_port = ENV.fetch('PORT', '3000')
Settings.gitskiff['hosts'] = [
  Settings.gitskiff.host,
  ( "#{Settings.gitskiff.host}:#{Settings.gitskiff.port}" if Settings.gitskiff.non_standard_port ),
  *( Rails.env.local? ? [ "localhost:#{dev_port}", "#{Settings.gitskiff.host}:#{dev_port}" ] : [] )
].compact.uniq

ConfigOptions.section(Settings.gitskiff, 'oauth')
Settings.gitskiff.oauth['mcp_url'] = "#{Settings.gitskiff.url}/mcp" if Settings.gitskiff.oauth['mcp_url'].blank?
Settings.gitskiff.oauth['dynamic_client_retention_days'] ||= 30
Settings.gitskiff['user']       ||= 'git'
Settings.gitskiff['signup_enabled'] ||= false
Settings.gitskiff['anonymous_git_access_enabled'] = true if Settings.gitskiff['anonymous_git_access_enabled'].nil?
Settings.gitskiff['username_changing_enabled'] = true if Settings.gitskiff['username_changing_enabled'].nil?
Settings.gitskiff['git_remote_fetch_queue'] ||= 20
Settings.gitskiff['git_local_fetch_queue']  ||= 20
Settings.gitskiff['repos_path']   ||= '/home/git/repositories/'
Settings.gitskiff['ssh_host']     ||= (Settings.gitskiff.host || 'localhost')
Settings.gitskiff['ssh_port']     ||= ENV.fetch('GITSKIFF_SSH_PORT', '22').to_i
Settings.gitskiff['ssh_user']     ||= Settings.gitskiff.user
Settings.gitskiff['owner_group']  ||= Settings.gitskiff.user
Settings.gitskiff['ssh_path_prefix'] ||=
  if Settings.gitskiff.ssh_port.to_i == 22
    "#{Settings.gitskiff.ssh_user}@#{Settings.gitskiff.ssh_host}:"
  else
    "ssh://#{Settings.gitskiff.ssh_user}@#{Settings.gitskiff.ssh_host}:#{Settings.gitskiff.ssh_port}/"
  end

# Git
ConfigOptions.section(Settings, 'git')
Settings.git['max_size']  ||= 5242880 # 5.megabytes
Settings.git['bin_path']  ||= '/usr/bin/git'
Settings.git['timeout']   ||= 10

#
# Redis
#
ConfigOptions.section(Settings, 'redis')['bin_path']   ||= '/usr/bin/redis-cli'

Settings['resque_backend'] ||= [ [ 'sto1(127.0.0.1)', '127.0.0.1' ] ]
Settings['new_namespace_list'] ||= [ '127.0.0.1' ]

# gitaly
ConfigOptions.section(Settings, 'gitaly')
Settings.gitaly['port'] ||= 9999

# mailer
ConfigOptions.section(Settings, 'mailer')
ConfigOptions.section(Settings.mailer, 'smtp')
Settings.mailer.smtp['address']             ||= 'localhost'
Settings.mailer.smtp['port']                ||= 25
Settings.mailer.smtp['domain']              ||= Settings.gitskiff.host
Settings.mailer.smtp['authentication']      ||= nil
Settings.mailer.smtp['enable_starttls_auto'] = true if Settings.mailer.smtp['enable_starttls_auto'].nil?
