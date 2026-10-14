# Loaded into every Ruby process of the rails image through RUBYOPT
# (Dockerfile.rails): puma, sidekiq, and `docker compose exec rails bin/rails
# console` alike, before Rails reads ENV.
#
# Fills each unset secret from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them. A no-op when the
# directory is absent.
dir = '/run/gitskiff/secrets'
if File.directory?(dir)
  {
    'GITSKIFF_INTERNAL_TOKEN' => 'internal_token',
    'SECRET_KEY_BASE' => 'secret_key_base',
    'ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY' => 'active_record_encryption_primary_key',
    'ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY' => 'active_record_encryption_deterministic_key',
    'ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT' => 'active_record_encryption_key_derivation_salt'
  }.each do |var, file|
    path = File.join(dir, file)
    ENV[var] = File.read(path).strip if ENV[var].to_s.empty? && File.readable?(path)
  end
end

# REDIS_URL (Sidekiq, cache, ActionCable) from REDIS_HOST / REDIS_PORT /
# REDIS_PASSWORD (docker/config.yml, docker/.env). The password is
# percent-encoded: redis-client decodes the URL userinfo
if ENV['REDIS_URL'].to_s.empty? && !ENV['REDIS_HOST'].to_s.empty?
  password = ENV['REDIS_PASSWORD'].to_s
  auth = password.empty? ? '' : ":#{password.gsub(/[^A-Za-z0-9\-._~]/) { |c| c.unpack1('H*').scan(/../).map { |h| "%#{h.upcase}" }.join }}@"
  ENV['REDIS_URL'] = "redis://#{auth}#{ENV['REDIS_HOST']}:#{ENV.fetch('REDIS_PORT', '6379')}/0"
end
