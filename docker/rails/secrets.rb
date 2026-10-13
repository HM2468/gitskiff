# Loaded into every Ruby process of the rails image through RUBYOPT
# (Dockerfile.rails): puma, sidekiq, and `docker compose exec rails bin/rails
# console` alike, before Rails reads ENV. Fills each variable left empty in
# compose.override.yml from the files the init-secrets service generated
# (docker/secrets/init.sh); a no-op when the directory is absent.
dir = '/run/gitskiff/secrets'
if File.directory?(dir)
  {
    'GITSKIFF_INTERNAL_TOKEN' => 'internal_token',
    'SECRET_KEY_BASE' => 'secret_key_base'
  }.each do |var, file|
    path = File.join(dir, file)
    ENV[var] = File.read(path).strip if ENV[var].to_s.empty? && File.readable?(path)
  end
end
